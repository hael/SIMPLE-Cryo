!@descr: reference-free registration of the frames of a movie, every patch and frame together on arrays
! A row is the band-limited Fourier components of one frame of one patch, the same list of components for every
! row of a stage. A patch's reference for a frame is the weighted sum of its shifted rows without that frame. A
! discrete stage on correlation maps is followed by a continuous one, both in lockstep over the rows. A movie's
! patches are aligned a batch at a time; the whole frame is one patch whose rows are read from the frames' spectra.
! The frames are a stack: one array in real space, or one of half spectra, the frame index last.
module simple_motion_align_batch
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: sp, dp, PI, TINY, L_BENCH_GLOB
use simple_error,                  only: simple_exception
use simple_defs_motion,            only: MOTION_BATCH_BYTES
use simple_image,                  only: fft_noshift_stack, ifft_noshift_stack
use simple_ftiter,                 only: ftiter
use simple_parameters,             only: parameters
use simple_timer,                  only: timer_int_kind, clock_count, clock_seconds_since
use simple_motion_correct_utils,   only: motion_align_row_weights
use simple_math,                   only: round2even
use simple_math_ft,                only: calc_fourier_index
use simple_magic_boxes,            only: find_larger_magic_box
use simple_linalg,                 only: svdfit
use simple_stat,                   only: corrs2weights
use simple_lm_solver,              only: lm_state, lm_box_problem, lm_options, LM_TRIAL
use simple_rnd,                    only: rnd_key, rnd_keyed, rnd_draw_key, RND_FAM_START_SHIFT
implicit none

public :: motion_align_batch, NALIGN_STEPS, ALIGN_STEP_LABELS, NALIGN_COUNTS, ALIGN_COUNT_LABELS
public :: run_all_motion_align_batch_tests
private
#include "simple_local_flags.inc"

real,             parameter :: SMALLSHIFT  = 1.          ! width of the start shifts' draw, pixels of the frame
real,             parameter :: SRCH_TOL    = 1.e-2       ! a frame's score moves only by more than this
real,             parameter :: TRS_CONT    = 5.          ! half-width of a continuous solve, pixels of the movie
real(dp),         parameter :: ROUND_FACTR = 1.e7_dp     ! a solve's relative stops, in machine epsilons
integer,          parameter :: MAXROUNDS   = 24          ! trial points a solve may take
integer,          parameter :: MINITS_DCORR = 3, MAXITS_DCORR = 10
integer,          parameter :: MINITS_CORR  = 2, MAXITS_CORR  = 5
integer,          parameter :: POLYDIM     = 4
integer,          parameter :: NRESUPDATES = 2
integer,          parameter :: LP_START = 1, LP_STOP = 2 ! the discrete stage's two sets of weights
integer,          parameter :: REF_CHUNK = 4096          ! components of a reference summed by one thread
! the steps of align that are timed
integer,          parameter :: STEP_GATHER = 1, STEP_ROWS = 2, STEP_SHIFT = 3, STEP_REF = 4, STEP_DISCRETE = 5
integer,          parameter :: STEP_CONTINUOUS = 6
integer,          parameter :: NALIGN_STEPS    = 6
character(len=*), parameter :: ALIGN_STEP_LABELS(NALIGN_STEPS) = [character(len=20) :: 'window gathering', &
    &'transforms and rows', 'row shifting', 'reference sum', 'discrete search', 'continuous search']
! what align counts: of each stage the patches' iterations, the rounds the batches ran, the rows a round
! scored, and what ended on a bound instead of on its test
integer,          parameter :: COUNT_D_ITERS = 1, COUNT_D_ROUNDS = 2, COUNT_D_TRIALS = 3, COUNT_D_BOUND = 4
integer,          parameter :: COUNT_C_ITERS = 5, COUNT_C_ROUNDS = 6, COUNT_C_TRIALS = 7, COUNT_C_SOLVES_BOUND = 8
integer,          parameter :: COUNT_C_BOUND = 9
integer,          parameter :: NALIGN_COUNTS = 9
character(len=*), parameter :: ALIGN_COUNT_LABELS(NALIGN_COUNTS) = [character(len=30) :: 'discrete iterations', &
    &'discrete rounds', 'discrete trials', 'discrete rows on the bound', 'continuous iterations', 'continuous rounds', &
    &'continuous trials', 'continuous solves on the bound', 'continuous rows on the bound']

! A stage's Fourier components (h,k), h >= 0, the same for every row: those of h = 0 first, then lines of
! constant k as runs of consecutive h, in the order of a half spectrum's memory
type :: band_list
    integer, allocatable :: hk(:,:)   ! (h,k), one a column
    integer, allocatable :: runs(:,:) ! beyond h = 0: k, first component, its h, length; one run a column
    integer              :: ncomp = 0, nh0 = 0
    integer              :: hmax  = 0, kmax = 0
end type band_list

type :: motion_align_batch
    private
    type(band_list)                   :: disc, cont     ! the bands of the two stages
    integer,              allocatable :: corners(:,:)   ! the first pixel of every patch in the frame, (2, patches)
    integer,              allocatable :: kmap(:)        ! a discrete component's second index in a map's half spectrum
    real,                 allocatable :: wdisc(:,:)     ! the discrete stage's weights, (component, LP_START | LP_STOP)
    real,                 allocatable :: wcont(:)       ! the continuous stage's weights, applied to its rows
    ! the rows of a batch, the batch index last
    real,                 allocatable :: win(:,:,:)     ! the patches' windows, each with its centre pixel first
    complex,              allocatable :: spec(:,:,:)    ! their half spectra
    complex,              allocatable :: rows(:,:,:)    ! (component, frame, patch of the batch), of the stage that runs
    complex,              allocatable :: rows_sh(:,:,:) ! the rows shifted
    complex,              allocatable :: refs(:,:)      ! a patch's weighted sum of its shifted rows, (component, patch)
    real,                 allocatable :: wref(:,:)      ! the weights that sum was made with, (frame, patch of the batch)
    complex,              allocatable :: cmaps(:,:,:)   ! the correlation maps' half spectra
    real,                 allocatable :: rmaps(:,:,:)   ! the correlation maps
    type(lm_state),       allocatable :: lm(:)          ! a row's continuous solve
    type(lm_box_problem), allocatable :: box(:)         ! and its point: the shift added to the row's
    type(lm_options)                  :: lm_opts
    ! of every patch of the movie
    real,                 allocatable :: shifts(:,:,:)  ! (frame, axis, patch), pixels of the frame
    real,                 allocatable :: frameweights(:,:)              ! (frame, patch)
    real,                 allocatable :: corrs(:,:)                     ! (frame, patch)
    real,                 allocatable :: corr(:)                        ! a patch's mean correlation
    integer(int64)                    :: batch_bytes            = MOTION_BATCH_BYTES ! the bytes the row arrays of a batch may take
    real(dp)                          :: rt_steps(NALIGN_STEPS) = 0._dp ! seconds of align's steps
    real                              :: hp = -1., lpstart = -1., lpstop = -1.
    real                              :: bfactor               = -1.    ! b-factor of the weights (below zero: none)
    real                              :: smpd                  = 0.     ! of the frames' first axis, which counts the bands
    real                              :: lengths(2)            = 0.     ! a patch's two sides in Angstrom
    real                              :: scale_factors(2)      = 1.     ! the correlation map's size over the patch's, per axis
    real                              :: movie_pixel(2)        = 1.     ! a pixel of the movie in pixels of the frame, per axis
    real                              :: trs(2)                = 10.    ! half-width of the discrete search, pixels of the frame
    integer                           :: ldim(2)               = 0      ! size of a patch
    integer                           :: ldim_sc(2)            = 0      ! size of a correlation map
    integer                           :: nframes               = 0
    integer                           :: npatches              = 0
    integer                           :: npatches_batch        = 0      ! patches a batch holds
    integer                           :: iwcrit                = 0
    integer                           :: fixed_frame           = 1
    integer                           :: counts(NALIGN_COUNTS) = 0      ! what the last align counted (ALIGN_COUNT_LABELS)
    logical                           :: fitshifts             = .false.
    logical                           :: existence             = .false.
  contains
    procedure          :: new
    generic            :: align => align_frames, align_spectra
    procedure          :: get_shifts
    procedure          :: get_weights
    procedure          :: get_corr
    procedure          :: get_step_seconds
    procedure          :: get_counts
    procedure          :: kill
    procedure, private :: align_frames
    procedure, private :: align_spectra
    procedure, private :: align_batches
    procedure, private :: set_crop
    procedure, private :: set_bands
    procedure, private :: alloc_batch
    procedure, private :: dealloc_batch
    procedure, private :: gather_windows
    procedure, private :: fill_rows
    procedure, private :: start_shifts
    procedure, private :: shift_rows
    procedure, private :: sum_refs
    procedure, private :: align_discrete
    procedure, private :: align_continuous
    procedure, private :: map_spectrum
    procedure, private :: row_norm
    procedure, private :: solver_terms
end type motion_align_batch

interface
    ! white-box tests (submodule simple_motion_align_batch_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_motion_align_batch_tests()
    end subroutine run_all_motion_align_batch_tests

    ! the kernels on rows and the lists of a band's components (submodule simple_motion_align_batch_kernels)
    module subroutine all_components( hmax, kmax, hk )
        integer,              intent(in)  :: hmax, kmax
        integer, allocatable, intent(out) :: hk(:,:)
    end subroutine all_components

    module subroutine make_band( hk, keep, band )
        integer,         intent(in)  :: hk(:,:)
        logical,         intent(in)  :: keep(:)
        type(band_list), intent(out) :: band
    end subroutine make_band

    pure module subroutine shift_row( nh0, hk, runs, hmax, kmax, shconst, shvec, row, row_sh )
        integer, intent(in)  :: nh0, hk(:,:), runs(:,:), hmax, kmax
        real,    intent(in)  :: shconst(2), shvec(2)
        complex, intent(in)  :: row(:)
        complex, intent(out) :: row_sh(:)
    end subroutine shift_row

    pure module subroutine row_corr_spectrum( nh0, runs, kmap, w, fw, ref, row_sh, cmap, sqsum_row, sqsum_ref )
        integer, intent(in)  :: nh0, runs(:,:), kmap(:)
        real,    intent(in)  :: w(:), fw
        complex, intent(in)  :: ref(:), row_sh(:)
        complex, intent(out) :: cmap(:,:)
        real,    intent(out) :: sqsum_row, sqsum_ref
    end subroutine row_corr_spectrum

    pure module subroutine map_peak( rmap, trs, peak, dshift )
        real,     intent(in)  :: rmap(:,:)
        integer,  intent(in)  :: trs(2)
        real,     intent(out) :: peak
        real(dp), intent(out) :: dshift(2)
    end subroutine map_peak

    pure module subroutine row_energies( nh0, fw, ref, row_sh, e_row, e_ref )
        integer,  intent(in)  :: nh0
        real,     intent(in)  :: fw
        complex,  intent(in)  :: ref(:), row_sh(:)
        real(dp), intent(out) :: e_row, e_ref
    end subroutine row_energies

    pure module subroutine row_shift_terms( nh0, hk, runs, hmax, kmax, shconst, fw, ref, row_sh, v, s )
        integer,  intent(in)  :: nh0, hk(:,:), runs(:,:), hmax, kmax
        real,     intent(in)  :: shconst(2), fw
        complex,  intent(in)  :: ref(:), row_sh(:)
        real(dp), intent(in)  :: v(2)
        real(dp), intent(out) :: s(6)
    end subroutine row_shift_terms

    pure module subroutine row_major_curv( nh0, hk, runs, shconst, fw, ref, row_sh, c )
        integer,  intent(in)  :: nh0, hk(:,:), runs(:,:)
        real,     intent(in)  :: shconst(2), fw
        complex,  intent(in)  :: ref(:), row_sh(:)
        real(dp), intent(out) :: c(3)
    end subroutine row_major_curv
end interface

contains

    ! Patches of ldim pixels, their first pixels in corners (one patch a column), nframes frames each. smpd is
    ! the frames' sampling on each axis; movie_pixel a pixel of the movie in pixels of the frames on each axis,
    ! for the search's half-widths, which like the other resolution limits and the weighting are the parameters'
    subroutine new( self, params, ldim, smpd, movie_pixel, nframes, corners, hp, bfactor, fixed_frame, fitshifts )
        class(motion_align_batch), intent(inout) :: self
        class(parameters),         intent(in)    :: params
        integer,                   intent(in)    :: ldim(2), nframes, corners(:,:), fixed_frame
        real,                      intent(in)    :: smpd(2), movie_pixel(2), hp, bfactor
        logical,                   intent(in)    :: fitshifts
        call self%kill
        if( nframes < 2 ) THROW_HARD('nframes < 2; simple_motion_align_batch: new')
        if( hp < 0. .or. params%lpstart < 0. .or. params%lpstop < 0. .or. params%lpstop > params%lpstart .or. hp < params%lpstart )then
            THROW_HARD('inconsistent resolutions limits; simple_motion_align_batch: new')
        endif
        self%ldim         = ldim
        self%smpd         = smpd(1)
        self%lengths      = real(ldim)*smpd
        self%nframes      = nframes
        self%npatches     = size(corners,2)
        self%corners      = corners
        self%hp           = hp
        self%lpstart      = max(2.*smpd(1), params%lpstart)
        self%lpstop       = max(2.*smpd(1), params%lpstop)
        self%bfactor      = -1.
        if( bfactor > 1.e-6 ) self%bfactor = bfactor
        self%movie_pixel  = movie_pixel
        self%trs          = movie_pixel*params%trs
        self%iwcrit       = params%wcrit_enum
        self%fixed_frame  = fixed_frame
        ! too few frames for a cubic over time
        self%fitshifts    = fitshifts .and. nframes >= 3*POLYDIM
        self%batch_bytes  = MOTION_BATCH_BYTES
        call self%set_crop
        call self%set_bands
        ! a solve stops as the bounded solver did that it replaces, or on its bound of rounds
        self%lm_opts%maxits        = MAXROUNDS
        self%lm_opts%predicted_tol = ROUND_FACTR*epsilon(1._dp)
        self%lm_opts%accepted_tol  = ROUND_FACTR*epsilon(1._dp)
        allocate(self%lm_opts%scale(2), source=1._dp)
        allocate(self%lm_opts%active(2), source=.true.)
        allocate(self%shifts(nframes,2,self%npatches), self%frameweights(nframes,self%npatches), &
            &self%corrs(nframes,self%npatches), self%corr(self%npatches))
        self%shifts       = 0.
        self%frameweights = 1./real(nframes)
        self%corrs        = -1.
        self%corr         = -1.
        self%existence    = .true.
    end subroutine new

    ! the size of the correlation maps: the patch cropped in Fourier space to the stop resolution
    subroutine set_crop( self )
        class(motion_align_batch), intent(inout) :: self
        real    :: smpd_sc, scale_factor
        integer :: box, ind, maxldim, magic_maxldim
        maxldim      = maxval(self%ldim)
        ind          = calc_fourier_index(self%lpstop, maxldim, self%smpd)
        scale_factor = min(1., real(2*(ind+1))/real(maxldim))
        box          = round2even(scale_factor*real(maxldim))
        scale_factor = min(1.,real(box)/real(maxldim))
        smpd_sc      = self%smpd / scale_factor
        if( 2.*smpd_sc > self%lpstop )then
            smpd_sc      = self%lpstop/2.
            scale_factor = min(1.,self%smpd/smpd_sc)
            box          = round2even(scale_factor*real(maxldim))
        endif
        ! fftw friendly dimensions
        magic_maxldim = find_larger_magic_box(box)
        if( (magic_maxldim.ne.box) .and. (magic_maxldim.lt.maxldim) )then
            box          = magic_maxldim
            scale_factor = real(box) / real(maxldim)
        endif
        if( self%ldim(1) > self%ldim(2) )then
            self%ldim_sc = [box, round2even(scale_factor*real(self%ldim(2)))]
        else
            self%ldim_sc = [round2even(scale_factor*real(self%ldim(1))), box]
        endif
        self%ldim_sc       = max(2,self%ldim_sc)
        self%scale_factors = real(self%ldim_sc)/real(self%ldim)
    end subroutine set_crop

    ! The bands of the two stages with their weights. The discrete stage's is what its weights leave of the
    ! correlation map's grid at the stop resolution. The continuous stage's is the shell of Fourier indices of the
    ! patch's own grid between hp and the stop resolution, both counted on the first axis, weighted by the b-factor
    subroutine set_bands( self )
        class(motion_align_batch), intent(inout) :: self
        type(ftiter) :: fit
        real,    allocatable :: w(:)
        integer, allocatable :: hk(:,:)
        real    :: spafreq, wh, wk
        integer :: lims(3,2), hmax, kmax, hplimsq, lplimsq, h, k, i, sq, top
        ! discrete: every component of the map's grid, then those with a weight
        hmax = self%ldim_sc(1)/2
        kmax = self%ldim_sc(2)/2
        call all_components(hmax, kmax, hk)
        allocate(w(size(hk,2)))
        top = min(self%ldim_sc(1)/2, self%ldim_sc(2)/2-1)
        call motion_align_row_weights(self%ldim, self%smpd, self%lengths, self%hp, self%lpstop, self%bfactor, top, hk, w)
        where( hk(2,:) > self%ldim_sc(2)/2-1 ) w = 0.
        call make_band(hk, w > 0., self%disc)
        allocate(self%wdisc(self%disc%ncomp,2), self%kmap(self%disc%ncomp))
        self%wdisc(:,LP_STOP) = pack(w, w > 0.)
        call motion_align_row_weights(self%ldim, self%smpd, self%lengths, self%hp, self%lpstart, self%bfactor, top, self%disc%hk, &
            &self%wdisc(:,LP_START))
        self%kmap = self%disc%hk(2,:) + 1 + merge(self%ldim_sc(2), 0, self%disc%hk(2,:) < 0)
        deallocate(hk, w)
        ! continuous
        call fit%new(self%ldim, self%smpd)
        lims    = fit%loop_lims(1, self%lpstop)
        hmax    = min(lims(1,2), self%ldim(1)/2)
        kmax    = min(lims(2,2), self%ldim(2)/2)
        hplimsq = fit%get_find(1, self%hp)**2
        lplimsq = fit%get_find(1, self%lpstop)**2
        call all_components(hmax, kmax, hk)
        allocate(w(size(hk,2)), source=0.)
        do i = 1,size(hk,2)
            h  = hk(1,i)
            k  = hk(2,i)
            sq = h*h + k*k
            if( sq < hplimsq .or. sq > lplimsq ) cycle
            w(i) = 1.
            if( self%bfactor > 1.e-6 )then
                spafreq = real(h)/self%lengths(1)
                wh      = exp(-spafreq*spafreq*self%bfactor/4.)
                spafreq = real(k)/self%lengths(2)
                wk      = exp(-spafreq*spafreq*self%bfactor/4.)
                w(i)    = wh * wk
            endif
        end do
        call make_band(hk, w > 0., self%cont)
        self%wcont = pack(w, w > 0.)
    end subroutine set_bands

    ! The row arrays of a batch, sized so that their bytes stay below the bound; a batch holds whole patches.
    ! A row's solve gets its arrays here, so that the rounds allocate nothing
    subroutine alloc_batch( self, l_spectra )
        class(motion_align_batch), intent(inout) :: self
        logical,                   intent(in)    :: l_spectra ! the rows are read from the frames' spectra
        integer(int64) :: bytes_row, bytes_patch
        integer        :: nrows, ncomp, irow
        call self%dealloc_batch
        ncomp     = max(self%disc%ncomp, self%cont%ncomp)
        bytes_row = 16_int64*ncomp + 8_int64*(self%ldim_sc(1)/2+1)*self%ldim_sc(2) + 4_int64*product(self%ldim_sc)
        if( .not. l_spectra ) bytes_row = bytes_row + 4_int64*product(self%ldim) + 8_int64*(self%ldim(1)/2+1)*self%ldim(2)
        bytes_patch         = self%nframes*bytes_row + 8_int64*ncomp
        self%npatches_batch = int(max(1_int64, min(int(self%npatches,int64), self%batch_bytes/bytes_patch)))
        nrows               = self%nframes*self%npatches_batch
        allocate(self%rows(ncomp,self%nframes,self%npatches_batch), self%rows_sh(ncomp,self%nframes,self%npatches_batch), &
            &self%refs(ncomp,self%npatches_batch), self%wref(self%nframes,self%npatches_batch), self%cmaps(self%ldim_sc(1)/2+1,self%ldim_sc(2),nrows), &
            &self%rmaps(self%ldim_sc(1),self%ldim_sc(2),nrows), self%lm(nrows), self%box(nrows))
        if( .not. l_spectra ) allocate(self%win(self%ldim(1),self%ldim(2),nrows), self%spec(self%ldim(1)/2+1,self%ldim(2),nrows))
        do irow = 1,nrows
            allocate(self%box(irow)%x(2), self%box(irow)%trial(2), self%box(irow)%lower(2), self%box(irow)%upper(2))
            self%box(irow)%bounded = .true.
            self%box(irow)%lower   = -real(TRS_CONT*self%movie_pixel,dp)
            self%box(irow)%upper   =  real(TRS_CONT*self%movie_pixel,dp)
            self%box(irow)%x       = 0._dp
            self%box(irow)%trial   = 0._dp
            call self%lm(irow)%begin(self%lm_opts, 0._dp, [0._dp,0._dp], reshape([0._dp,0._dp,0._dp,0._dp], [2,2]))
        end do
    end subroutine alloc_batch

    subroutine dealloc_batch( self )
        class(motion_align_batch), intent(inout) :: self
        if( allocated(self%win)     ) deallocate(self%win)
        if( allocated(self%spec)    ) deallocate(self%spec)
        if( allocated(self%rows)    ) deallocate(self%rows)
        if( allocated(self%rows_sh) ) deallocate(self%rows_sh)
        if( allocated(self%refs)    ) deallocate(self%refs)
        if( allocated(self%wref)    ) deallocate(self%wref)
        if( allocated(self%cmaps)   ) deallocate(self%cmaps)
        if( allocated(self%rmaps)   ) deallocate(self%rmaps)
        if( allocated(self%lm)      ) deallocate(self%lm)
        if( allocated(self%box)     ) deallocate(self%box)
    end subroutine dealloc_batch

    ! Aligns the frames of every patch, cut from the frames in real space. A frame starts within half a pixel of
    ! rest by a keyed draw (draw_scope: the run's seed, the movie and the pass). The frames' weights are
    ! frameweights, or follow from the correlations
    subroutine align_frames( self, frames, draw_scope, frameweights )
        class(motion_align_batch), intent(inout) :: self
        real, contiguous,          intent(in)    :: frames(:,:,:)
        type(rnd_key),             intent(in)    :: draw_scope
        real, optional,            intent(in)    :: frameweights(:)
        if( .not. self%existence ) THROW_HARD('not instantiated; simple_motion_align_batch: align')
        if( size(frames,3) /= self%nframes ) THROW_HARD('inconsistent number of frames; simple_motion_align_batch: align')
        call self%align_batches(draw_scope, frames=frames, frameweights=frameweights)
    end subroutine align_frames

    ! Aligns whole frames given as their half spectra, as fft leaves an image: the one patch is the frame
    subroutine align_spectra( self, spectra, draw_scope, frameweights )
        class(motion_align_batch), intent(inout) :: self
        complex, contiguous,       intent(in)    :: spectra(:,:,:)
        type(rnd_key),             intent(in)    :: draw_scope
        real,    optional,         intent(in)    :: frameweights(:)
        if( .not. self%existence ) THROW_HARD('not instantiated; simple_motion_align_batch: align')
        if( size(spectra,3) /= self%nframes ) THROW_HARD('inconsistent number of frames; simple_motion_align_batch: align')
        if( self%npatches /= 1 .or. size(spectra,1) /= self%ldim(1)/2+1 .or. size(spectra,2) /= self%ldim(2) )then
            THROW_HARD('frames in Fourier space are one patch of their own size; simple_motion_align_batch: align')
        endif
        call self%align_batches(draw_scope, spectra=spectra, frameweights=frameweights)
    end subroutine align_spectra

    ! the two stages on every batch of patches: of frames in real space, or of the spectra of whole frames
    subroutine align_batches( self, draw_scope, frames, spectra, frameweights )
        class(motion_align_batch),     intent(inout) :: self
        type(rnd_key),                 intent(in)    :: draw_scope
        real,    contiguous, optional, intent(in)    :: frames(:,:,:)
        complex, contiguous, optional, intent(in)    :: spectra(:,:,:)
        real,    optional,             intent(in)    :: frameweights(:)
        integer(timer_int_kind) :: t
        integer                 :: first, nlive
        self%rt_steps = 0._dp
        self%counts   = 0
        if( present(frameweights) )then
            self%frameweights = spread(frameweights, 2, self%npatches)
        else
            self%frameweights = 1./real(self%nframes)
        endif
        call self%alloc_batch(present(spectra))
        do first = 1,self%npatches,self%npatches_batch
            nlive = min(self%npatches_batch, self%npatches - first + 1)
            if( present(frames) ) call self%gather_windows(frames, first, nlive)
            if( L_BENCH_GLOB ) t = clock_count()
            call self%fill_rows(self%disc, nlive, spectra)
            if( L_BENCH_GLOB ) self%rt_steps(STEP_ROWS) = self%rt_steps(STEP_ROWS) + clock_seconds_since(t)
            call self%start_shifts(draw_scope, first, nlive, present(spectra))
            call self%align_discrete(first, nlive, .not. present(frameweights))
            if( L_BENCH_GLOB ) t = clock_count()
            call self%fill_rows(self%cont, nlive, spectra, self%wcont)
            if( L_BENCH_GLOB ) self%rt_steps(STEP_ROWS) = self%rt_steps(STEP_ROWS) + clock_seconds_since(t)
            call self%align_continuous(first, nlive, .not. present(frameweights))
        end do
        call self%dealloc_batch
    end subroutine align_batches

    ! The windows of nlive patches from first on, cut from the frames and transformed in one batch. A window is
    ! stored with its centre pixel first, where the transform has its origin
    subroutine gather_windows( self, frames, first, nlive )
        class(motion_align_batch), intent(inout) :: self
        real, contiguous,          intent(in)    :: frames(:,:,:)
        integer,                   intent(in)    :: first, nlive
        integer(timer_int_kind) :: t
        integer                 :: iframe, ib, irow, x0, y0, nx, ny, hx, hy
        nx = self%ldim(1)
        ny = self%ldim(2)
        hx = nx/2
        hy = ny/2
        if( L_BENCH_GLOB ) t = clock_count()
        !$omp parallel do collapse(2) default(shared) private(ib,iframe,irow,x0,y0) schedule(static) proc_bind(close)
        do ib = 1,nlive
            do iframe = 1,self%nframes
                irow = (ib-1)*self%nframes + iframe
                x0   = self%corners(1,first+ib-1) - 1
                y0   = self%corners(2,first+ib-1) - 1
                self%win(1:hx,   1:hy,   irow) = frames(x0+hx+1:x0+nx, y0+hy+1:y0+ny, iframe)
                self%win(hx+1:nx,1:hy,   irow) = frames(x0+1:x0+hx,    y0+hy+1:y0+ny, iframe)
                self%win(1:hx,   hy+1:ny,irow) = frames(x0+hx+1:x0+nx, y0+1:y0+hy,    iframe)
                self%win(hx+1:nx,hy+1:ny,irow) = frames(x0+1:x0+hx,    y0+1:y0+hy,    iframe)
            end do
        end do
        !$omp end parallel do
        if( L_BENCH_GLOB )then
            self%rt_steps(STEP_GATHER) = self%rt_steps(STEP_GATHER) + clock_seconds_since(t)
            t = clock_count()
        endif
        call fft_noshift_stack(self%win(:,:,:nlive*self%nframes), self%spec(:,:,:nlive*self%nframes))
        if( L_BENCH_GLOB ) self%rt_steps(STEP_ROWS) = self%rt_steps(STEP_ROWS) + clock_seconds_since(t)
    end subroutine gather_windows

    ! The rows of a stage: a band's components of the windows' spectra, or of the frames' own (spectra) when the
    ! one patch is the whole frame; times w, a weight a component, when given
    subroutine fill_rows( self, band, nlive, spectra, w )
        class(motion_align_batch),     intent(inout) :: self
        type(band_list),               intent(in)    :: band
        integer,                       intent(in)    :: nlive
        complex, contiguous, optional, intent(in)    :: spectra(:,:,:)
        real,    optional,             intent(in)    :: w(:)
        integer :: iframe, ib, irow, i, ny
        ny = self%ldim(2)
        if( present(spectra) )then
            !$omp parallel do collapse(2) default(shared) private(iframe,i) schedule(static) proc_bind(close)
            do iframe = 1,self%nframes
                do i = 1,band%ncomp
                    self%rows(i,iframe,1) = spectra(band%hk(1,i)+1, band%hk(2,i)+1+merge(ny,0,band%hk(2,i)<0), iframe)
                end do
            end do
            !$omp end parallel do
        else
            !$omp parallel do collapse(2) default(shared) private(ib,iframe,irow,i) schedule(static) proc_bind(close)
            do ib = 1,nlive
                do iframe = 1,self%nframes
                    irow = (ib-1)*self%nframes + iframe
                    do i = 1,band%ncomp
                        self%rows(i,iframe,ib) = self%spec(band%hk(1,i)+1, band%hk(2,i)+1+merge(ny,0,band%hk(2,i)<0), irow)
                    end do
                end do
            end do
            !$omp end parallel do
        endif
        if( .not. present(w) ) return
        !$omp parallel do collapse(2) default(shared) private(ib,iframe) schedule(static) proc_bind(close)
        do ib = 1,nlive
            do iframe = 1,self%nframes
                self%rows(:band%ncomp,iframe,ib) = w * self%rows(:band%ncomp,iframe,ib)
            end do
        end do
        !$omp end parallel do
    end subroutine fill_rows

    ! every frame but the fixed one starts within half a pixel of rest, in pixels of the correlation map: a
    ! frame's draw depends on its key alone
    subroutine start_shifts( self, draw_scope, first, nlive, l_spectra )
        class(motion_align_batch), intent(inout) :: self
        type(rnd_key),             intent(in)    :: draw_scope
        integer,                   intent(in)    :: first, nlive
        logical,                   intent(in)    :: l_spectra ! the patch is the whole frame, keyed as patch 0
        type(rnd_key) :: key
        integer       :: ip, iframe, axis
        do ip = first,first+nlive-1
            key = rnd_draw_key(draw_scope, 0, RND_FAM_START_SHIFT, reference=merge(0, ip, l_spectra))
            do iframe = 1,self%nframes
                key%particle = iframe
                do axis = 1,2
                    key%ordinal = axis
                    self%shifts(iframe,axis,ip) = (real(rnd_keyed(key))-.5)*SMALLSHIFT*self%scale_factors(axis)
                end do
            end do
            self%shifts(self%fixed_frame,:,ip) = 0.
        end do
    end subroutine start_shifts

    ! the rows of every patch that is not done, each moved by minus its shift, on the grid whose shift constant
    ! (2 pi over its size) is shconst
    subroutine shift_rows( self, band, shconst, first, nlive, done )
        class(motion_align_batch), intent(inout) :: self
        type(band_list),           intent(in)    :: band
        real,                      intent(in)    :: shconst(2)
        integer,                   intent(in)    :: first, nlive
        logical,                   intent(in)    :: done(:)
        integer(timer_int_kind) :: t
        integer                 :: ib, iframe
        if( L_BENCH_GLOB ) t = clock_count()
        !$omp parallel do collapse(2) default(shared) private(ib,iframe) schedule(static) proc_bind(close)
        do ib = 1,nlive
            do iframe = 1,self%nframes
                if( done(ib) ) cycle
                call shift_row(band%nh0, band%hk, band%runs, band%hmax, band%kmax, shconst, &
                    &-self%shifts(iframe,:,first+ib-1), self%rows(:band%ncomp,iframe,ib), self%rows_sh(:band%ncomp,iframe,ib))
            end do
        end do
        !$omp end parallel do
        if( L_BENCH_GLOB ) self%rt_steps(STEP_SHIFT) = self%rt_steps(STEP_SHIFT) + clock_seconds_since(t)
    end subroutine shift_rows

    ! The reference sums of every patch that is not done, with the frames' weights as they are now: these stay
    ! the weights of the sum, with which a frame is taken out of it again, whatever the frames' weights become.
    ! A component's sum runs over the frames in their order, whatever the chunks the threads take
    subroutine sum_refs( self, ncomp, first, nlive, done )
        class(motion_align_batch), intent(inout) :: self
        integer,                   intent(in)    :: ncomp, first, nlive
        logical,                   intent(in)    :: done(:)
        integer(timer_int_kind) :: t
        integer                 :: ib, ichunk, lo, hi, iframe
        if( L_BENCH_GLOB ) t = clock_count()
        do ib = 1,nlive
            if( .not. done(ib) ) self%wref(:,ib) = self%frameweights(:,first+ib-1)
        end do
        !$omp parallel do collapse(2) default(shared) private(ib,ichunk,lo,hi,iframe) schedule(static) proc_bind(close)
        do ib = 1,nlive
            do ichunk = 1,(ncomp-1)/REF_CHUNK+1
                if( done(ib) ) cycle
                lo = (ichunk-1)*REF_CHUNK + 1
                hi = min(ncomp, ichunk*REF_CHUNK)
                self%refs(lo:hi,ib) = cmplx(0.,0.)
                do iframe = 1,self%nframes
                    self%refs(lo:hi,ib) = self%refs(lo:hi,ib) + self%wref(iframe,ib) * self%rows_sh(lo:hi,iframe,ib)
                end do
            end do
        end do
        !$omp end parallel do
        if( L_BENCH_GLOB ) self%rt_steps(STEP_REF) = self%rt_steps(STEP_REF) + clock_seconds_since(t)
    end subroutine sum_refs

    ! The discrete stage in lockstep: an iteration shifts the rows of every patch that is not done, sums the
    ! patches' references, scores every row by the peak of its correlation map and moves it there. The shifts
    ! enter in pixels of the map and leave in pixels of the frame
    subroutine align_discrete( self, first, nlive, l_calc_frameweights )
        class(motion_align_batch), intent(inout) :: self
        integer,                   intent(in)    :: first, nlive
        logical,                   intent(in)    :: l_calc_frameweights
        integer(timer_int_kind) :: t
        real(dp)                :: dshift(2)
        real                    :: prev(self%nframes,2,self%npatches_batch), norm(self%nframes,self%npatches_batch)
        real                    :: shconst(2), peak
        integer                 :: trs(2), iw(self%npatches_batch), lp_updates(self%npatches_batch)
        integer                 :: iter, ib, ip, iframe, irow
        logical                 :: done(self%npatches_batch), fit(self%npatches_batch), valid(self%nframes,self%npatches_batch)
        logical                 :: live(self%nframes*self%npatches_batch)
        shconst    = PI/(real(self%ldim_sc)/2.)
        ! the interpolation's neighbours stay inside the map
        trs        = max(0, min(max(1,floor(self%trs*self%scale_factors)), self%ldim_sc/2-2))
        iw         = LP_START
        lp_updates = 1
        fit        = self%fitshifts
        done       = .false.
        done(nlive+1:) = .true.
        do iter = 1,MAXITS_DCORR
            if( all(done) ) exit
            self%counts(COUNT_D_ROUNDS) = self%counts(COUNT_D_ROUNDS) + 1
            self%counts(COUNT_D_ITERS)  = self%counts(COUNT_D_ITERS)  + count(.not. done)
            self%counts(COUNT_D_TRIALS) = self%counts(COUNT_D_TRIALS) + count(.not. done)*self%nframes
            !$omp parallel do default(shared) private(ib,ip) schedule(static) proc_bind(close)
            do ib = 1,nlive
                if( done(ib) ) cycle
                ip = first + ib - 1
                if( iter == MAXITS_DCORR ) iw(ib) = LP_STOP
                prev(:,:,ib) = self%shifts(:,:,ip)
                if( iter > 1 .and. fit(ib) ) call fit_track(self%fixed_frame, self%shifts(:,:,ip))
                call recenter(self%fixed_frame, self%shifts(:,:,ip))
            end do
            !$omp end parallel do
            call self%shift_rows(self%disc, shconst, first, nlive, done)
            call self%sum_refs(self%disc%ncomp, first, nlive, done)
            ! correlation maps, their peaks, the moves
            if( L_BENCH_GLOB ) t = clock_count()
            live = .false.
            !$omp parallel do collapse(2) default(shared) private(ib,iframe,irow) schedule(static) proc_bind(close)
            do ib = 1,nlive
                do iframe = 1,self%nframes
                    if( done(ib) ) cycle
                    irow = (ib-1)*self%nframes + iframe
                    call self%map_spectrum(ib, iframe, iw(ib), norm(iframe,ib), valid(iframe,ib))
                    live(irow) = valid(iframe,ib)
                end do
            end do
            !$omp end parallel do
            call ifft_noshift_stack(self%cmaps, self%rmaps, live)
            !$omp parallel do collapse(2) default(shared) private(ib,ip,iframe,irow,peak,dshift) schedule(static) proc_bind(close)
            do ib = 1,nlive
                do iframe = 1,self%nframes
                    if( done(ib) ) cycle
                    ip   = first + ib - 1
                    irow = (ib-1)*self%nframes + iframe
                    self%corrs(iframe,ip) = 0.
                    if( .not. valid(iframe,ib) ) cycle
                    call map_peak(self%rmaps(:,:,irow), trs, peak, dshift)
                    self%corrs(iframe,ip) = peak / norm(iframe,ib)
                    valid(iframe,ib)      = ieee_is_finite(self%corrs(iframe,ip))
                    if( valid(iframe,ib) )then
                        self%shifts(iframe,:,ip) = real(real(self%shifts(iframe,:,ip),dp) + dshift)
                    else
                        self%corrs(iframe,ip) = 0.
                    endif
                end do
            end do
            !$omp end parallel do
            if( L_BENCH_GLOB ) self%rt_steps(STEP_DISCRETE) = self%rt_steps(STEP_DISCRETE) + clock_seconds_since(t)
            ! weights and convergence, a patch at a time
            do ib = 1,nlive
                if( done(ib) ) cycle
                ip = first + ib - 1
                if( .not. all(valid(:,ib)) ) fit(ib) = .false.
                self%corr(ip) = real(sum(real(self%corrs(:,ip),dp)) / real(self%nframes,dp))
                if( l_calc_frameweights ) self%frameweights(:,ip) = corrs2weights(self%corrs(:,ip), self%iwcrit)
                if( iter == 1 ) cycle
                if( track_rmsd(prev(:,:,ib), self%shifts(:,:,ip)) < 0.5_dp )then
                    lp_updates(ib) = lp_updates(ib) + 1
                    if( lp_updates(ib) > NRESUPDATES .and. iter >= MINITS_DCORR )then
                        done(ib) = .true.
                        cycle
                    endif
                    iw(ib) = LP_STOP
                endif
            end do
        end do
        self%counts(COUNT_D_BOUND) = self%counts(COUNT_D_BOUND) + count(.not. done)*self%nframes
        do ip = first,first+nlive-1
            call recenter(self%fixed_frame, self%shifts(:,:,ip))
            self%shifts(:,1,ip) = self%shifts(:,1,ip) / self%scale_factors(1)
            self%shifts(:,2,ip) = self%shifts(:,2,ip) / self%scale_factors(2)
        end do
    end subroutine align_discrete

    ! The continuous stage in lockstep, on two levels. An outer iteration of every patch that is not done shifts
    ! its rows, sums its reference and solves every frame's shift against the reference less that frame; the
    ! solves run in rounds, each round evaluating the trial points of all rows whose solve is not done. A solve
    ! is done for its reference only: the next iteration starts it anew from the frame's shift. A patch keeps the
    ! shifts and weights of its best iteration and is done by the correlation's and the shifts' change
    subroutine align_continuous( self, first, nlive, l_calc_frameweights )
        class(motion_align_batch), intent(inout) :: self
        integer,                   intent(in)    :: first, nlive
        logical,                   intent(in)    :: l_calc_frameweights
        integer(timer_int_kind) :: t
        real(dp)                :: denom(self%nframes,self%npatches_batch), f0(self%nframes,self%npatches_batch)
        real(dp)                :: g0(2,self%nframes,self%npatches_batch), curv0(2,2,self%nframes,self%npatches_batch)
        real(dp)                :: corr_saved(self%npatches_batch), corr_prev(self%npatches_batch), corr, corrfrac
        real(dp)                :: f, g(2), curv(2,2)
        real                    :: prev(self%nframes,2,self%npatches_batch), shifts_saved(self%nframes,2,self%npatches_batch)
        real                    :: weights_saved(self%nframes,self%npatches_batch), shconst(2), found
        integer                 :: iter, round, ib, ip, iframe, irow
        logical                 :: done(self%npatches_batch), started(self%nframes,self%npatches_batch)
        logical                 :: live(self%nframes,self%npatches_batch)
        shconst = PI/(real(self%ldim)/2.)
        done    = .false.
        done(nlive+1:) = .true.
        started = .false.
        ! a short last batch leaves rows without a patch: they are never live
        live    = .false.
        do iter = 0,MAXITS_CORR
            if( all(done) ) exit
            ! iteration 0 scores the start; iteration 1 solves against its references
            if( iter /= 1 )then
                call self%shift_rows(self%cont, shconst, first, nlive, done)
                call self%sum_refs(self%cont%ncomp, first, nlive, done)
            endif
            if( L_BENCH_GLOB ) t = clock_count()
            if( iter /= 1 )then
                ! a row's normaliser and its terms at rest: a row or a reference without energy is not solved
                !$omp parallel do collapse(2) default(shared) private(ib,iframe) schedule(static) proc_bind(close)
                do ib = 1,nlive
                    do iframe = 1,self%nframes
                        if( done(ib) ) cycle
                        call self%row_norm(ib, iframe, denom(iframe,ib), started(iframe,ib))
                        if( started(iframe,ib) ) call self%solver_terms(shconst, ib, iframe, denom(iframe,ib), [0._dp,0._dp], &
                            &f0(iframe,ib), g0(:,iframe,ib), curv0(:,:,iframe,ib))
                    end do
                end do
                !$omp end parallel do
            endif
            if( iter == 0 )then
                do ib = 1,nlive
                    ip = first + ib - 1
                    do iframe = 1,self%nframes
                        self%corrs(iframe,ip) = 0.
                        if( started(iframe,ib) ) self%corrs(iframe,ip) = real(-f0(iframe,ib))
                    end do
                    corr_saved(ib)       = sum(real(self%corrs(:,ip),dp)) / real(self%nframes,dp)
                    corr_prev(ib)        = corr_saved(ib)
                    self%corr(ip)        = real(corr_saved(ib))
                    if( l_calc_frameweights ) self%frameweights(:,ip) = corrs2weights(self%corrs(:,ip), self%iwcrit)
                    shifts_saved(:,:,ib) = self%shifts(:,:,ip)
                    weights_saved(:,ib)  = self%frameweights(:,ip)
                end do
                if( L_BENCH_GLOB ) self%rt_steps(STEP_CONTINUOUS) = self%rt_steps(STEP_CONTINUOUS) + clock_seconds_since(t)
                cycle
            endif
            self%counts(COUNT_C_ITERS) = self%counts(COUNT_C_ITERS) + count(.not. done)
            ! every solve starts at rest, with its terms there
            !$omp parallel do collapse(2) default(shared) private(ib,iframe,irow) schedule(static) proc_bind(close)
            do ib = 1,nlive
                do iframe = 1,self%nframes
                    live(iframe,ib) = .false.
                    if( done(ib) ) cycle
                    prev(iframe,:,ib) = self%shifts(iframe,:,first+ib-1)
                    if( .not. started(iframe,ib) ) cycle
                    irow = (ib-1)*self%nframes + iframe
                    self%box(irow)%x     = 0._dp
                    self%box(irow)%trial = 0._dp
                    call self%lm(irow)%begin(self%lm_opts, f0(iframe,ib), g0(:,iframe,ib), curv0(:,:,iframe,ib))
                    live(iframe,ib) = self%lm(irow)%advance(self%box(irow)) == LM_TRIAL
                end do
            end do
            !$omp end parallel do
            ! a round: the terms of every live row at its trial point, and its solve's next move
            do round = 1,MAXROUNDS
                if( .not. any(live) ) exit
                self%counts(COUNT_C_ROUNDS) = self%counts(COUNT_C_ROUNDS) + 1
                self%counts(COUNT_C_TRIALS) = self%counts(COUNT_C_TRIALS) + count(live)
                !$omp parallel do collapse(2) default(shared) private(ib,iframe,irow,f,g,curv) schedule(static) proc_bind(close)
                do ib = 1,nlive
                    do iframe = 1,self%nframes
                        if( .not. live(iframe,ib) ) cycle
                        irow = (ib-1)*self%nframes + iframe
                        call self%solver_terms(shconst, ib, iframe, denom(iframe,ib), self%box(irow)%trial, f, g, curv)
                        call self%lm(irow)%supply(self%box(irow), f, g, curv)
                        live(iframe,ib) = self%lm(irow)%advance(self%box(irow)) == LM_TRIAL
                    end do
                end do
                !$omp end parallel do
            end do
            ! the moves, the scores, the weights and the patches' test
            do ib = 1,nlive
                if( done(ib) ) cycle
                ip = first + ib - 1
                do iframe = 1,self%nframes
                    if( .not. started(iframe,ib) )then
                        self%corrs(iframe,ip) = 0.
                        cycle
                    endif
                    irow = (ib-1)*self%nframes + iframe
                    self%shifts(iframe,:,ip) = real(real(self%shifts(iframe,:,ip),dp) + self%box(irow)%x)
                    found = real(-self%lm(irow)%outcome%f)
                    if( abs(found - self%corrs(iframe,ip)) > SRCH_TOL ) self%corrs(iframe,ip) = found
                    if( .not. self%lm(irow)%outcome%converged .and. self%lm(irow)%outcome%niter >= MAXROUNDS )then
                        self%counts(COUNT_C_SOLVES_BOUND) = self%counts(COUNT_C_SOLVES_BOUND) + 1
                    endif
                end do
                corr          = sum(real(self%corrs(:,ip),dp)) / real(self%nframes,dp)
                self%corr(ip) = real(corr)
                if( l_calc_frameweights ) self%frameweights(:,ip) = corrs2weights(self%corrs(:,ip), self%iwcrit)
                if( corr >= corr_saved(ib) )then
                    corr_saved(ib)       = corr
                    weights_saved(:,ib)  = self%frameweights(:,ip)
                    shifts_saved(:,:,ib) = self%shifts(:,:,ip)
                endif
                corrfrac = 1._dp
                if( ieee_is_finite(corr) )then
                    if( corr /= 0._dp ) corrfrac = corr_prev(ib) / corr
                endif
                corr_prev(ib) = corr
                if( iter < MINITS_CORR .or. corrfrac <= 0.999_dp ) cycle
                if( track_rmsd(prev(:,:,ib), self%shifts(:,:,ip)) < 0.1_dp ) done(ib) = .true.
            end do
            if( L_BENCH_GLOB ) self%rt_steps(STEP_CONTINUOUS) = self%rt_steps(STEP_CONTINUOUS) + clock_seconds_since(t)
        end do
        self%counts(COUNT_C_BOUND) = self%counts(COUNT_C_BOUND) + count(.not. done)*self%nframes
        ! the best iteration of every patch
        do ib = 1,nlive
            ip = first + ib - 1
            self%corr(ip)           = real(corr_saved(ib))
            self%shifts(:,:,ip)     = shifts_saved(:,:,ib)
            self%frameweights(:,ip) = weights_saved(:,ib)
            call recenter(self%fixed_frame, self%shifts(:,:,ip))
        end do
    end subroutine align_continuous

    ! The half spectrum of a row's correlation map with its patch's reference less the row itself, into the
    ! maps' array, weighted by the discrete stage's set iw; norm normalises the map's peak, and the row is valid
    ! when it and that reference have energy
    subroutine map_spectrum( self, ib, iframe, iw, norm, valid )
        class(motion_align_batch), intent(inout) :: self
        integer,                   intent(in)    :: ib, iframe, iw
        real,                      intent(out)   :: norm
        logical,                   intent(out)   :: valid
        real :: sqsum_row, sqsum_ref
        call row_corr_spectrum(self%disc%nh0, self%disc%runs, self%kmap, self%wdisc(:,iw), self%wref(iframe,ib), &
            &self%refs(:self%disc%ncomp,ib), self%rows_sh(:self%disc%ncomp,iframe,ib), &
            &self%cmaps(:,:,(ib-1)*self%nframes+iframe), sqsum_row, sqsum_ref)
        norm  = 0.
        valid = .false.
        if( ieee_is_finite(sqsum_row) .and. ieee_is_finite(sqsum_ref) )then
            valid = sqsum_row >= TINY .and. sqsum_ref > 0.
        endif
        if( .not. valid ) return
        norm  = sqrt(sqsum_row*sqsum_ref)
        valid = ieee_is_finite(norm)
        if( valid ) valid = norm > 0.
    end subroutine map_spectrum

    ! What normalises a row's correlation with its patch's reference less the row itself in the continuous
    ! stage; a row or such a reference without energy is not solved
    subroutine row_norm( self, ib, iframe, denom, started )
        class(motion_align_batch), intent(in)  :: self
        integer,                   intent(in)  :: ib, iframe
        real(dp),                  intent(out) :: denom
        logical,                   intent(out) :: started
        real(dp) :: e_row, e_ref
        call row_energies(self%cont%nh0, self%wref(iframe,ib), self%refs(:self%cont%ncomp,ib), &
            &self%rows_sh(:self%cont%ncomp,iframe,ib), e_row, e_ref)
        ! an energy that is zero or not a number leaves a normaliser that is zero or not finite
        denom   = sqrt(e_ref*e_row)
        started = ieee_is_finite(denom)
        if( started ) started = denom > 0._dp
        if( .not. started ) denom = 0._dp
    end subroutine row_norm

    ! What a row's solve takes at one more shift of v pixels: the cost (minus the correlation with its patch's
    ! reference less the row itself), its gradient, and as curvature the cost's Hessian where that is positive
    ! definite. Elsewhere it is the matrix that bounds the Hessian from above at every shift, times the row's
    ! correlation: positive semi-definite, and of the size the Hessian has at the peak of a row as noisy as this
    subroutine solver_terms( self, shconst, ib, iframe, denom, v, f, g, curv )
        class(motion_align_batch), intent(in)  :: self
        real,                      intent(in)  :: shconst(2)
        integer,                   intent(in)  :: ib, iframe
        real(dp),                  intent(in)  :: denom, v(2)
        real(dp),                  intent(out) :: f, g(2), curv(2,2)
        real(dp) :: s(6), c(3)
        call row_shift_terms(self%cont%nh0, self%cont%hk, self%cont%runs, self%cont%hmax, self%cont%kmax, shconst, &
            &self%wref(iframe,ib), self%refs(:self%cont%ncomp,ib), self%rows_sh(:self%cont%ncomp,iframe,ib), v, s)
        f = -s(1) / denom
        g = s(2:3) / denom
        c = s(4:6)
        if( .not. (c(1) > 0._dp .and. c(1)*c(3) - c(2)*c(2) > 0._dp) )then
            call row_major_curv(self%cont%nh0, self%cont%hk, self%cont%runs, shconst, self%wref(iframe,ib), &
                &self%refs(:self%cont%ncomp,ib), self%rows_sh(:self%cont%ncomp,iframe,ib), c)
            c = max(-f, real(SRCH_TOL,dp)) * c
        endif
        curv = reshape([c(1), c(2), c(2), c(3)], [2,2]) / denom
    end subroutine solver_terms

    ! TRACKS OF SHIFTS

    ! a track of shifts (frames x 2) with the fixed frame's taken off
    pure subroutine recenter( fixed_frame, shifts )
        integer, intent(in)    :: fixed_frame
        real,    intent(inout) :: shifts(:,:)
        shifts(:,1) = shifts(:,1) - shifts(fixed_frame,1)
        shifts(:,2) = shifts(:,2) - shifts(fixed_frame,2)
    end subroutine recenter

    ! root mean square over the frames of the change between two tracks of shifts (frames x 2)
    pure real(dp) function track_rmsd( prev, shifts )
        real, intent(in) :: prev(:,:), shifts(:,:)
        track_rmsd = sqrt(sum(real(shifts - prev,dp)**2) / real(size(shifts,1),dp))
    end function track_rmsd

    ! a track of shifts replaced by its cubic over time, time counted from the fixed frame
    subroutine fit_track( fixed_frame, shifts )
        integer, intent(in)    :: fixed_frame
        real,    intent(inout) :: shifts(:,:)
        real(dp) :: x(size(shifts,1)), y(size(shifts,1)), sig(size(shifts,1))
        real(dp) :: coeffs(POLYDIM,2), v(POLYDIM,POLYDIM), w(POLYDIM), chisq
        integer  :: iframe, axis
        x   = (/(real(iframe-fixed_frame,dp),iframe=1,size(shifts,1))/)
        sig = 1.d0
        do axis = 1,2
            y = real(shifts(:,axis),dp)
            call svdfit(x, y, sig, coeffs(:,axis), v, w, chisq, poly)
        end do
        do iframe = 1,size(shifts,1)
            shifts(iframe,1) = real(dot_product(coeffs(:,1), poly(x(iframe), POLYDIM)))
            shifts(iframe,2) = real(dot_product(coeffs(:,2), poly(x(iframe), POLYDIM)))
        end do
    end subroutine fit_track

    function poly( p, n ) result( res )
        real(dp), intent(in) :: p
        integer,  intent(in) :: n
        real(dp) :: res(n)
        res = [1.d0, p, p*p, p*p*p]
    end function poly

    ! GETTERS

    ! a patch's shifts (frames x 2), in pixels of the frame
    subroutine get_shifts( self, ipatch, shifts )
        class(motion_align_batch), intent(in)  :: self
        integer,                   intent(in)  :: ipatch
        real,                      intent(out) :: shifts(self%nframes,2)
        shifts = self%shifts(:,:,ipatch)
    end subroutine get_shifts

    ! the weights a patch's frames ended with
    subroutine get_weights( self, ipatch, frameweights )
        class(motion_align_batch), intent(in)  :: self
        integer,                   intent(in)  :: ipatch
        real,                      intent(out) :: frameweights(self%nframes)
        frameweights = self%frameweights(:,ipatch)
    end subroutine get_weights

    ! a patch's mean correlation of a frame with its reference
    pure real function get_corr( self, ipatch )
        class(motion_align_batch), intent(in) :: self
        integer,                   intent(in) :: ipatch
        get_corr = self%corr(ipatch)
    end function get_corr

    ! the seconds of the last align's steps (ALIGN_STEP_LABELS)
    pure function get_step_seconds( self ) result( seconds )
        class(motion_align_batch), intent(in) :: self
        real(dp) :: seconds(NALIGN_STEPS)
        seconds = self%rt_steps
    end function get_step_seconds

    ! what the last align counted (ALIGN_COUNT_LABELS)
    pure function get_counts( self ) result( counts )
        class(motion_align_batch), intent(in) :: self
        integer :: counts(NALIGN_COUNTS)
        counts = self%counts
    end function get_counts

    subroutine kill( self )
        class(motion_align_batch), intent(inout) :: self
        call self%dealloc_batch
        if( allocated(self%corners)       ) deallocate(self%corners)
        if( allocated(self%kmap)          ) deallocate(self%kmap)
        if( allocated(self%wdisc)         ) deallocate(self%wdisc)
        if( allocated(self%wcont)         ) deallocate(self%wcont)
        if( allocated(self%disc%hk)       ) deallocate(self%disc%hk, self%disc%runs)
        if( allocated(self%cont%hk)       ) deallocate(self%cont%hk, self%cont%runs)
        if( allocated(self%lm_opts%scale) ) deallocate(self%lm_opts%scale, self%lm_opts%active)
        if( allocated(self%shifts)        ) deallocate(self%shifts)
        if( allocated(self%frameweights)  ) deallocate(self%frameweights)
        if( allocated(self%corrs)         ) deallocate(self%corrs)
        if( allocated(self%corr)          ) deallocate(self%corr)
        self%nframes   = 0
        self%npatches  = 0
        self%existence = .false.
    end subroutine kill

end module simple_motion_align_batch
