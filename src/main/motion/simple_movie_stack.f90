!@descr: one movie of motion correction as a stack: its frames on the work grid as one array, their half spectra as another, and what correcting the movie finds
! The native frames are read, multiplied by the gain and repaired as images, then padded to an efficient size and
! reduced a batch at a time to half spectra on the work grid, an efficient size at or above the output's. Alignment,
! shift, patches, weights and warp work on it; a sum is cropped to the output size and trimmed to the native
! frame's share of it. What the solvers find is converted here, on hand-over and nowhere else: to the model in
! native pixels, to the row in its own.
module simple_movie_stack
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: dp, logfhandle, L_BENCH_GLOB
use simple_error,                  only: simple_exception
use simple_string,                 only: string
use simple_string_utils,           only: int2str
use simple_fileio,                 only: basename, fname2format
use simple_syslib,                 only: file_exists
use simple_imghead,                only: find_ldim_nptcls
use simple_is_check_assert,        only: is_even
use simple_magic_boxes,            only: find_larger_efficient_size, scaled_frame_sizes
use simple_stat,                   only: moment
use simple_timer,                  only: timer_int_kind, tic, toc
use simple_defs_motion,            only: MOTION_BATCH_BYTES
use simple_parameters,             only: parameters
use simple_image,                  only: image, fft_crop_frames, crop_spectra, ifft_stack, shift_stack, dose_weight_stack
use simple_eer_factory,            only: eer_decoder
use simple_motion_correct,         only: cure_outliers
use simple_motion_correct_utils,   only: correct_gain, calc_eer_fraction, eer_scale_movie_convention
use simple_motion_align_batch,     only: motion_align_batch, NALIGN_STEPS, ALIGN_STEP_LABELS, NALIGN_COUNTS, ALIGN_COUNT_LABELS
use simple_motion_patched,         only: motion_patched
use simple_motion_model,           only: motion_model
use simple_rnd,                    only: rnd_scope_key, rnd_seed_if_given, rnd_lane, RND_PROG_MOTION, RND_PASS_REPAIR, &
    &RND_PASS_GLOBAL, RND_PASS_PATCH, RND_PASS_RETRY
implicit none

public :: movie_stack
public :: run_all_movie_stack_tests
private
#include "simple_local_flags.inc"

logical, parameter :: FITSHIFTS = .true.
! the three sizes whose full-frame transforms are counted
integer, parameter :: AT_PADDED = 1, AT_WORK = 2, AT_OUT = 3

! benchmarking (L_BENCH_GLOB): the wall seconds of a movie's steps, the patch search's over its tries, and what
! the aligner counted for the whole frames and, over the tries, for the patches; the patches of all tries
type :: movie_bench
    real(dp) :: rt_header = 0._dp, rt_alloc = 0._dp, rt_read = 0._dp, rt_decode = 0._dp, rt_gain = 0._dp, rt_cure = 0._dp
    real(dp) :: rt_crop = 0._dp, rt_model = 0._dp, rt_global = 0._dp, rt_shift = 0._dp, rt_real = 0._dp
    real(dp) :: rt_patch_search = 0._dp, rt_patch_fit = 0._dp, rt_patch_plot = 0._dp
    real(dp) :: rt_forctf = 0._dp, rt_dose = 0._dp, rt_mic = 0._dp
    real(dp) :: rt_global_steps(NALIGN_STEPS) = 0._dp, rt_patch_steps(NALIGN_STEPS) = 0._dp
    integer  :: counts_global(NALIGN_COUNTS) = 0, counts_patch(NALIGN_COUNTS) = 0, npatches_searched = 0
end type movie_bench

type :: movie_stack
    private
    complex,               allocatable :: spectra(:,:,:)      ! the work frames' half spectra as fft leaves an image, the frame index last
    real,                  allocatable :: frames(:,:,:)       ! the work frames in real space, made from the shifted spectra
    real,                  allocatable :: shifts(:,:)         ! the whole frames' shifts, (frame, axis), work pixels
    real,                  allocatable :: frameweights(:)
    integer,               allocatable :: pos_outliers(:,:)   ! the repaired pixels of the statistical detection
    class(motion_patched), allocatable :: patches             ! the last search in patches and its model
    class(motion_model),   allocatable :: model
    class(parameters),     pointer     :: p_ptr          => null()
    ! the bytes one batch of native frames may take with its spectra, native and on the work grid
    integer(int64)                     :: batch_bytes    = MOTION_BATCH_BYTES
    ! the movie's keyed draws: the seed, the movie as a key field, and the pass the next patch search is
    integer(int64)                     :: draw_seed      = 0_int64
    integer                            :: draw_movie     = 0
    integer                            :: patch_pass     = RND_PASS_PATCH
    integer                            :: nframes        = 0
    integer                            :: nframes_batch  = 0  ! native frames reduced together
    integer                            :: fixed_frame    = 0  ! the frame the others are aligned to
    integer                            :: ldim(2)        = 0  ! of a native frame
    integer                            :: ldim_padded(2) = 0  ! of the frame that is transformed: the native one padded on its high side
    integer                            :: ldim_work(2)   = 0  ! of the frames that are aligned, shifted, weighted and warped
    integer                            :: ldim_out(2)    = 0  ! of a sum, as the crop of its spectrum leaves it
    integer                            :: ldim_mic(2)    = 0  ! of the micrograph that is delivered: a sum trimmed on its high side
    integer                            :: ntransforms(3) = 0  ! full-frame transforms taken at the padded, the work and the output size
    real                               :: smpd           = 0. ! of the native frames
    real                               :: smpd_scaled    = 0. ! of the sums, nominal: the native one over the scale
    real                               :: smpd_work(2)   = 0. ! of the work frames, an axis, as the crop of the spectra leaves it
    real                               :: hp             = 0. ! high-pass limit of the alignment
    real                               :: total_dose     = 0. ! in e/A2
    real                               :: kv             = 300.
    real                               :: patch_bid      = 0. ! RMS local offset of the last search in patches
    type(movie_bench)                  :: bench
  contains
    procedure          :: new
    procedure          :: plain_sum
    procedure          :: align
    procedure          :: shift_frames
    procedure          :: align_patches
    procedure          :: sum_shifted
    procedure          :: sum_warped
    procedure          :: write_model
    procedure          :: get_smpd
    procedure          :: get_patch_bid
    procedure          :: write_bench_context
    procedure          :: write_bench_timings
    procedure          :: write_bench_patch_steps
    procedure          :: kill
    procedure, private :: reduce
    procedure, private :: sum_spectra
    procedure, private :: sum_frames_warped
    procedure, private :: invert_sum
    procedure, private :: native_per_work
    procedure, private :: mic_per_work
end type movie_stack

interface
    ! white-box tests (submodule simple_movie_stack_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_movie_stack_tests()
    end subroutine run_all_movie_stack_tests
end interface

contains

    ! Reads the movie, multiplies its frames by the gain, repairs them and reduces them to the spectra of the
    ! work frames. smpd is the sampling of the movie's header, kv the voltage
    subroutine new( self, params, movie, smpd, kv, gainref )
        class(movie_stack),          intent(inout) :: self
        class(parameters), target,   intent(in)    :: params
        class(string),               intent(in)    :: movie
        real,                        intent(in)    :: smpd, kv
        class(string),     optional, intent(in)    :: gainref ! gain reference filename
        type(image), allocatable :: movie_frames(:)
        type(eer_decoder)       :: eer
        type(image)             :: gain_img
        type(string)            :: movie_name
        integer(timer_int_kind) :: t
        real                    :: dimo4, dose_per_frame, scale
        integer                 :: ldim(3), ldim_input(2), iframe, n_eer_frames, eer_fraction, total_nframes
        logical                 :: l_eer
        call self%kill
        self%bench       = movie_bench()
        self%ntransforms = 0
        self%patch_pass  = RND_PASS_PATCH
        self%patch_bid   = 0.
        self%kv          = 300.
        if( L_BENCH_GLOB ) t = tic()
        self%p_ptr => params
        ! a movie's draws follow from its file name and the seed, not from the worker, the list or the threads
        movie_name      = basename(movie)
        self%draw_seed  = rnd_seed_if_given()
        self%draw_movie = rnd_lane(movie_name%to_fnv1a_int64())
        self%total_dose = params%total_dose
        eer_fraction    = 0
        ! get number of frames & dim from stack
        select case(fname2format(movie))
            case('K')
                ! EER case, we need to determine fractionation
                l_eer = .true.
                call find_ldim_nptcls(movie, ldim, n_eer_frames)
                if( params%l_eer_fraction )then
                    eer_fraction    = params%eer_fraction
                    self%nframes    = floor(real(n_eer_frames)/real(eer_fraction))
                    ! because we ignore the last eer frames we need to update the dose
                    self%total_dose = self%total_dose * real(self%nframes) * real(eer_fraction) / real(n_eer_frames)
                else
                    if( .not. params%l_dose_weight ) THROW_HARD('Either EER_FRACTION or TOTAL_DOSE must be defined; movie_stack: new')
                    call calc_eer_fraction(n_eer_frames, params%fraction_dose_target, self%total_dose, self%nframes, eer_fraction)
                endif
                write(logfhandle,'(A,2I6)')'>>> NUMBER OF FRACTIONS; EER FRAMES PER FRACTION: ', self%nframes, eer_fraction
                if( params%l_dose_weight )write(logfhandle,'(A,F8.2)')'>>> EFFECTIVE TOTAL DOSE:', self%total_dose
            case DEFAULT
                call find_ldim_nptcls(movie, ldim, self%nframes)
                l_eer = .false.
        end select
        ! The model constructor and decoder require the original input values.
        ldim_input = ldim(1:2)
        self%smpd  = smpd
        if( l_eer ) call eer_scale_movie_convention(smpd, ldim_input, params%eer_upsampling, self%smpd, ldim(1:2))
        self%ldim     = ldim(1:2)
        ldim(3)       = 1
        total_nframes = self%nframes
        ! the stack's transforms take even sizes: say so before the frames are read
        if( .not. is_even(self%ldim) )then
            THROW_HARD('odd frame size, '//int2str(self%ldim(1))//' x '//int2str(self%ldim(2))//', is not supported: '//movie%to_char())
        endif
        if( self%nframes < 2 ) THROW_HARD('fewer than 2 frames in movie: '//movie%to_char())
        ! dose weighting prep
        dose_per_frame = 0.
        if( params%l_dose_weight )then
            self%kv        = kv
            dose_per_frame = self%total_dose / real(self%nframes)
            if( params%max_dose > 0.001 )then
                ! adjusting number of frames for maximum dose
                self%total_dose = 0.0
                do iframe = 1,self%nframes
                    self%total_dose = self%total_dose + dose_per_frame ! e/A2
                    if( self%total_dose > params%max_dose ) exit
                enddo
                self%nframes = min(iframe,self%nframes)
            endif
            if( self%nframes < 2 ) THROW_HARD('fewer than 2 frames within max_dose in movie: '//movie%to_char())
        endif
        ! The sizes, an axis at a time. The frame is padded to an efficient size; a movie that is not scaled keeps
        ! its sampling
        scale = 1.
        if( params%scale_movies < 0.99 ) scale = params%scale_movies
        self%ldim_padded = find_larger_efficient_size(self%ldim)
        call scaled_frame_sizes(self%ldim, self%ldim_padded, scale, self%ldim_out, self%ldim_work, self%ldim_mic)
        self%smpd_scaled = self%smpd/params%scale_movies
        self%smpd_work   = self%smpd*(real(self%ldim_padded)/real(self%ldim_work))
        ! set fixed frame to central one
        self%fixed_frame = nint(0.5*real(self%nframes))
        ! set reslims
        dimo4   = (real(minval(self%ldim_out)) * self%smpd_scaled) / 4.
        self%hp = min(dimo4,1000.)
        allocate(movie_frames(self%nframes))
        allocate(self%shifts(self%nframes,2), self%frameweights(self%nframes), source=0.)
        self%frameweights = 1./real(self%nframes)
        ! check gain reference existence
        if( present(gainref) )then
            if( .not.file_exists(gainref) ) THROW_HARD('gain reference: '//gainref%to_char()//' not found; movie_stack: new')
        endif
        if( L_BENCH_GLOB ) self%bench%rt_header = toc(t)
        ! allocate & read frames
        if( l_eer )then
            if( L_BENCH_GLOB ) t = tic()
            call eer%new(movie, smpd, params%eer_upsampling) ! 4K, default
            if( L_BENCH_GLOB )then
                self%bench%rt_read = toc(t)
                t = tic()
            endif
            call eer%decode(movie_frames, eer_fraction)
            if( L_BENCH_GLOB ) self%bench%rt_decode = toc(t)
        else
            if( L_BENCH_GLOB ) t = tic()
            !$omp parallel do schedule(guided) default(shared) private(iframe) proc_bind(close)
            do iframe=1,self%nframes
                call movie_frames(iframe)%new(ldim, self%smpd, wthreads=.false.)
            enddo
            !$omp end parallel do
            if( L_BENCH_GLOB )then
                self%bench%rt_alloc = toc(t)
                t = tic()
            endif
            do iframe=1,self%nframes
                call movie_frames(iframe)%read(movie, iframe)
            end do
            if( L_BENCH_GLOB ) self%bench%rt_read = toc(t)
        endif
        ! gain reference & outliers detections
        if( L_BENCH_GLOB ) t = tic()
        if( present(gainref) )then
            if( l_eer )then
                call correct_gain(movie_frames, gainref, gain_img, eerdecoder=eer)
            else
                call correct_gain(movie_frames, gainref, gain_img)
            endif
        endif
        if( L_BENCH_GLOB )then
            self%bench%rt_gain = toc(t)
            t = tic()
        endif
        call cure_outliers(movie_frames, rnd_scope_key(self%draw_seed, RND_PROG_MOTION, RND_PASS_REPAIR, self%draw_movie), &
            &l_eer, gain_img, self%pos_outliers)
        call gain_img%kill
        call eer%kill
        if( L_BENCH_GLOB )then
            self%bench%rt_cure = toc(t)
            t = tic()
        endif
        call self%reduce(movie_frames)
        deallocate(movie_frames)
        if( L_BENCH_GLOB )then
            self%bench%rt_crop = toc(t)
            t = tic()
        endif
        allocate(self%model)
        call self%model%new(params, movie, ldim_input, smpd, self%nframes, self%ldim_padded, self%ldim_work, self%ldim_out, &
            &self%ldim_mic, self%smpd_scaled, total_nframes, self%fixed_frame, self%kv, dose_per_frame, eer_fraction, gain=gainref)
        call self%model%set_outlier_coords(self%pos_outliers)
        if( L_BENCH_GLOB ) self%bench%rt_model = toc(t)
    end subroutine new

    ! The native frames padded and reduced to the half spectra of the work frames, a batch of frames at a time: a
    ! batch is transformed and cropped together where its frames are, and then released. A frame's spectrum does
    ! not depend on its batch
    subroutine reduce( self, movie_frames )
        class(movie_stack), intent(inout) :: self
        type(image),        intent(inout) :: movie_frames(:)
        integer(int64) :: bytes_frame
        integer        :: first, last, iframe, nxc
        nxc                = self%ldim_work(1)/2 + 1
        ! a native frame, its half spectrum, and the work frame's half spectrum
        bytes_frame        = 4_int64*product(int(self%ldim,int64)) + 8_int64*(self%ldim(1)/2+1)*self%ldim(2) + &
            &8_int64*nxc*self%ldim_work(2)
        self%nframes_batch = int(max(1_int64, min(int(self%nframes,int64), self%batch_bytes/bytes_frame)))
        allocate(self%spectra(nxc,self%ldim_work(2),self%nframes))
        do first = 1,self%nframes,self%nframes_batch
            last = min(self%nframes, first + self%nframes_batch - 1)
            call fft_crop_frames(movie_frames(first:last), self%ldim_padded, self%spectra(:,:,first:last))
            !$omp parallel do schedule(static) default(shared) private(iframe) proc_bind(close)
            do iframe = first,last
                call movie_frames(iframe)%kill
            end do
            !$omp end parallel do
        end do
        self%ntransforms(AT_PADDED) = self%nframes
    end subroutine reduce

    ! The sum of the frames as they were reduced, for display: call it before the frames are shifted
    subroutine plain_sum( self, mic )
        class(movie_stack), intent(inout) :: self
        class(image),       intent(inout) :: mic
        integer(timer_int_kind) :: t
        real                    :: weights(self%nframes)
        if( L_BENCH_GLOB ) t = tic()
        weights = 1.
        call self%sum_spectra(weights, mic)
        if( L_BENCH_GLOB ) self%bench%rt_crop = self%bench%rt_crop + toc(t)
    end subroutine plain_sum

    ! The whole frames aligned to the fixed one: their shifts and weights. The model takes the shifts in native pixels
    subroutine align( self, bfactor )
        class(movie_stack), intent(inout) :: self
        real,               intent(in)    :: bfactor
        type(motion_align_batch) :: aligner
        integer(timer_int_kind)  :: t
        real(dp)                 :: to_native(2)
        real                     :: ave, sdev, var, minw, maxw, corr
        logical                  :: err_stat
        if( L_BENCH_GLOB ) t = tic()
        to_native = self%native_per_work()
        ! the whole frame is the aligner's one patch, at the sampling the crop left the frames with on each axis
        call aligner%new(self%p_ptr, self%ldim_work, self%smpd_work, real(1._dp/to_native), self%nframes, reshape([1,1], [2,1]), &
            &self%hp, bfactor, self%fixed_frame, FITSHIFTS)
        call aligner%align(self%spectra, rnd_scope_key(self%draw_seed, RND_PROG_MOTION, RND_PASS_GLOBAL, self%draw_movie))
        call aligner%get_weights(1, self%frameweights)
        corr = aligner%get_corr(1)
        call aligner%get_shifts(1, self%shifts)
        self%bench%rt_global_steps = aligner%get_step_seconds()
        self%bench%counts_global   = aligner%get_counts()
        call aligner%kill
        if( .not. all(ieee_is_finite(self%frameweights)) ) THROW_HARD('nonfinite integration weights from motion correction')
        if( sum(self%frameweights) <= 0. )then
            THROW_WARN('no usable frame-to-reference correlation; using uniform frame weights')
            self%frameweights = 1./real(self%nframes)
        endif
        if( corr < 0. )then
            write(logfhandle,'(a,7x,f7.4)') '>>> OPTIMAL CORRELATION:', corr
            THROW_WARN('OPTIMAL CORRELATION < 0.0')
        endif
        if( L_BENCH_GLOB ) self%bench%rt_global = toc(t)
        ! deals with reference frame convention
        select case(trim(self%p_ptr%mcconvention))
            case('relion','first')
                self%shifts(:,1) = self%shifts(:,1) - self%shifts(1,1)
                self%shifts(:,2) = self%shifts(:,2) - self%shifts(1,2)
            case DEFAULT
                ! using central frame
        end select
        call self%model%set_frameweights(self%frameweights)
        call self%model%set_drift_offsets(real(to_native(1)*self%shifts(:,1)), real(to_native(2)*self%shifts(:,2)))
        call moment(self%frameweights, ave, sdev, var, err_stat)
        minw = minval(self%frameweights)
        maxw = maxval(self%frameweights)
        write(logfhandle,'(a,7x,4f7.4)') '>>> WEIGHTS AVE/SDEV/MIN/MAX :', ave, sdev, minw, maxw
    end subroutine align

    ! every frame moved by minus its shift
    subroutine shift_frames( self )
        class(movie_stack), intent(inout) :: self
        integer(timer_int_kind) :: t
        if( L_BENCH_GLOB ) t = tic()
        call shift_stack(self%ldim_work, -transpose(self%shifts), self%spectra)
        if( L_BENCH_GLOB ) self%bench%rt_shift = toc(t)
    end subroutine shift_frames

    ! The shifted frames aligned in npatch patches and the polynomial model of their local motion fitted. rmsd is
    ! the fit's residual on each axis in the micrograph's pixels, which the acceptance test and the row take;
    ! shift_fname names the plot of the shifts and comes back as the file written
    subroutine align_patches( self, bfactor, npatch, shift_fname, rmsd )
        class(movie_stack), intent(inout) :: self
        real,               intent(in)    :: bfactor
        integer,            intent(in)    :: npatch(2)
        class(string),      intent(inout) :: shift_fname
        real,               intent(out)   :: rmsd(2)
        real(dp), allocatable :: polyn(:), patch_shifts(:,:,:,:), centers(:,:,:)
        integer,  allocatable :: lims(:,:,:,:)
        real,     allocatable :: bounds(:,:,:,:)
        integer(timer_int_kind) :: t
        real(dp)                :: to_native(2), to_mic(2)
        real                    :: rmsd_work(2)
        integer                 :: polysz, axis
        call self%model%add_patches(npatch(1), npatch(2))
        if( .not. allocated(self%frames) )then
            if( L_BENCH_GLOB ) t = tic()
            allocate(self%frames(self%ldim_work(1),self%ldim_work(2),self%nframes))
            call ifft_stack(self%spectra, self%frames)
            self%ntransforms(AT_WORK) = self%ntransforms(AT_WORK) + self%nframes
            if( L_BENCH_GLOB ) self%bench%rt_real = toc(t)
        endif
        to_native = self%native_per_work()
        to_mic    = self%mic_per_work()
        if( .not. allocated(self%patches) ) allocate(self%patches)
        ! the polynomial runs over the native field: its first to its last sample, in work pixels
        call self%patches%new(self%p_ptr, npatch, real(self%ldim-1,dp)/to_native, real(1._dp/to_native))
        write(logfhandle,'(A,I2,A3,I2,A1)') '>>> PATCH-BASED REFINEMENT (',npatch(1),' x ',npatch(2),')'
        call self%patches%set_fitshifts(FITSHIFTS)
        call self%patches%set_frameweights(self%frameweights)
        call self%patches%set_fixed_frame(self%fixed_frame)
        call self%patches%set_interp_fixed_frame(self%fixed_frame)
        call self%patches%set_bfactor(bfactor)
        call self%patches%correct(self%hp, self%smpd_work, self%frames, shift_fname, &
            &rnd_scope_key(self%draw_seed, RND_PROG_MOTION, self%patch_pass, self%draw_movie), global_shifts=self%shifts)
        self%patch_pass = RND_PASS_RETRY
        call self%patches%add_bench(self%bench%rt_patch_search, self%bench%rt_patch_fit, self%bench%rt_patch_plot, self%bench%rt_patch_steps, self%bench%counts_patch)
        self%bench%npatches_searched = self%bench%npatches_searched + product(npatch)
        ! The hand-over, each value from the solver's own. A displacement, a coefficient or a residual of an axis
        ! takes that axis's ratio; a one-based position is that ratio times its distance from the first sample
        rmsd_work = self%patches%get_polyfit_rmsd()
        rmsd      = real(to_mic*rmsd_work)
        call self%model%set_fit_rmsd(real(to_native*rmsd_work))
        call self%patches%get_poly4star(polyn, patch_shifts, centers, lims)
        call self%model%set_local_offsets(real(to_native(1)*patch_shifts(1,:,:,:)), real(to_native(2)*patch_shifts(2,:,:,:)))
        polysz = size(polyn)/2
        call self%model%set_model_coeffs(to_native(1)*polyn(1:polysz), to_native(2)*polyn(polysz+1:2*polysz))
        allocate(bounds(npatch(1),npatch(2),2,2))
        do axis = 1,2
            centers(:,:,axis)  = 1._dp + to_native(axis)*(centers(:,:,axis) - 1._dp)
            bounds(:,:,axis,:) = real(1._dp + to_native(axis)*real(lims(:,:,axis,:)-1,dp))
        end do
        call self%model%set_patch_geometry(real(centers), bounds)
        ! RMS local offset over frames and the patch grid fitted, each component in the micrograph's pixels
        self%patch_bid = sqrt(real((to_mic(1)**2*sum(patch_shifts(1,:,:,:)**2) + to_mic(2)**2*sum(patch_shifts(2,:,:,:)**2)) / &
            &real(size(patch_shifts(1,:,:,:)),dp)))
    end subroutine align_patches

    ! The two sums of the frames shifted as a whole: forctf with the weight 1/nframes, then intg with the frames'
    ! weights after the dose weights, when asked for, have been applied to the spectra
    subroutine sum_shifted( self, intg, forctf )
        class(movie_stack), intent(inout) :: self
        class(image),       intent(inout) :: intg, forctf
        integer(timer_int_kind) :: t
        real                    :: weights(self%nframes)
        if( L_BENCH_GLOB ) t = tic()
        weights = 1. / real(self%nframes)
        call self%sum_spectra(weights, forctf)
        if( L_BENCH_GLOB )then
            self%bench%rt_forctf = toc(t)
            t = tic()
        endif
        if( self%p_ptr%l_dose_weight )then
            call dose_weight_stack(self%ldim_work, real(self%ldim_padded)*self%smpd, self%total_dose, self%kv, self%spectra)
        endif
        if( L_BENCH_GLOB )then
            self%bench%rt_dose = toc(t)
            t = tic()
        endif
        call self%sum_spectra(self%frameweights, intg)
        if( L_BENCH_GLOB ) self%bench%rt_mic = toc(t)
    end subroutine sum_shifted

    ! The two sums of the frames warped by the patch model: forctf with the weight 1/nframes; then, when asked
    ! for, the dose weights on the spectra and the frames made from them again; then intg with the frames' weights
    subroutine sum_warped( self, intg, forctf )
        class(movie_stack), intent(inout) :: self
        class(image),       intent(inout) :: intg, forctf
        integer(timer_int_kind) :: t
        real                    :: weights(self%nframes)
        if( .not. allocated(self%patches) ) THROW_HARD('no patch model to warp the frames by; movie_stack: sum_warped')
        if( L_BENCH_GLOB ) t = tic()
        weights = 1. / real(self%nframes)
        call self%sum_frames_warped(weights, forctf)
        if( L_BENCH_GLOB ) self%bench%rt_forctf = toc(t)
        if( self%p_ptr%l_dose_weight )then
            if( L_BENCH_GLOB ) t = tic()
            call dose_weight_stack(self%ldim_work, real(self%ldim_padded)*self%smpd, self%total_dose, self%kv, self%spectra)
            call ifft_stack(self%spectra, self%frames)
            self%ntransforms(AT_WORK) = self%ntransforms(AT_WORK) + self%nframes
            if( L_BENCH_GLOB ) self%bench%rt_dose = toc(t)
        endif
        if( L_BENCH_GLOB ) t = tic()
        call self%sum_frames_warped(self%frameweights, intg)
        if( L_BENCH_GLOB ) self%bench%rt_mic = toc(t)
    end subroutine sum_warped

    ! mic in real space: the frames warped by the patch model on the work grid and summed, each times its weight.
    ! The warp reads a frame between its pixels, so it is made where the frames are. Where that is the output grid
    ! the sum is the micrograph; else it is transformed once and its spectrum cropped as a frame's in the reduction
    subroutine sum_frames_warped( self, weights, mic )
        class(movie_stack), intent(inout) :: self
        real,               intent(in)    :: weights(:)
        class(image),       intent(inout) :: mic
        complex, allocatable :: cropped(:,:,:)
        real,    pointer     :: psum(:,:,:)
        type(image) :: warped(1)
        if( all(self%ldim_work == self%ldim_out) )then
            ! a transform and its inverse would keep every component and add their rounding: the warp writes the
            ! native frame's share of the sum
            call mic%new([self%ldim_mic(1),self%ldim_mic(2),1], self%smpd_scaled)
            call mic%get_rmat_ptr(psum)
            call self%patches%gen_micrograph(self%frames, weights, psum(:,:,1))
            return
        endif
        call warped(1)%new([self%ldim_work(1),self%ldim_work(2),1], self%smpd_work(1), wthreads=.false.)
        call warped(1)%get_rmat_ptr(psum)
        call self%patches%gen_micrograph(self%frames, weights, psum(:,:,1))
        allocate(cropped(self%ldim_out(1)/2+1,self%ldim_out(2),1))
        call fft_crop_frames(warped, self%ldim_work, cropped)
        self%ntransforms(AT_WORK) = self%ntransforms(AT_WORK) + 1
        call warped(1)%kill
        call self%invert_sum(cropped, mic)
    end subroutine sum_frames_warped

    ! mic in real space: the sum of the spectra in the frames' order, each times its weight, cropped to the output size
    subroutine sum_spectra( self, weights, mic )
        class(movie_stack), intent(inout) :: self
        real,               intent(in)    :: weights(:)
        class(image),       intent(inout) :: mic
        complex, allocatable :: csum(:,:,:), cropped(:,:,:)
        integer :: iframe, k
        allocate(csum(size(self%spectra,1),size(self%spectra,2),1), cropped(self%ldim_out(1)/2+1,self%ldim_out(2),1))
        !$omp parallel do default(shared) private(k,iframe) schedule(static) proc_bind(close)
        do k = 1,self%ldim_work(2)
            csum(:,k,1) = cmplx(0.,0.)
            do iframe = 1,self%nframes
                csum(:,k,1) = csum(:,k,1) + weights(iframe) * self%spectra(:,k,iframe)
            end do
        end do
        !$omp end parallel do
        call crop_spectra(csum, cropped)
        deallocate(csum)
        call self%invert_sum(cropped, mic)
    end subroutine sum_spectra

    ! mic in real space from a sum's half spectrum on the output grid: its one inverse transform, and the trim on
    ! the high side to the native frame's share where the frame was padded. The first sample stays the first
    subroutine invert_sum( self, cropped, mic )
        class(movie_stack), intent(inout) :: self
        complex,            intent(in)    :: cropped(:,:,:)
        class(image),       intent(inout) :: mic
        complex, pointer :: pcmat(:,:,:)
        real,    pointer :: pwhole(:,:,:), ptrimmed(:,:,:)
        type(image) :: whole
        self%ntransforms(AT_OUT) = self%ntransforms(AT_OUT) + 1
        if( all(self%ldim_mic == self%ldim_out) )then
            call mic%new([self%ldim_out(1),self%ldim_out(2),1], self%smpd_scaled)
            call mic%zero_and_flag_ft
            call mic%get_cmat_ptr(pcmat)
            pcmat(:,:,1) = cropped(:,:,1)
            call mic%ifft
            return
        endif
        call whole%new([self%ldim_out(1),self%ldim_out(2),1], self%smpd_scaled)
        call whole%zero_and_flag_ft
        call whole%get_cmat_ptr(pcmat)
        pcmat(:,:,1) = cropped(:,:,1)
        call whole%ifft
        call whole%get_rmat_ptr(pwhole)
        call mic%new([self%ldim_mic(1),self%ldim_mic(2),1], self%smpd_scaled)
        call mic%get_rmat_ptr(ptrimmed)
        ptrimmed(:,:,1) = pwhole(:self%ldim_mic(1),:self%ldim_mic(2),1)
        call whole%kill
    end subroutine invert_sum

    ! the model as a STAR file and as its binary file; patch_accepted says whether its patch model is to be used
    subroutine write_model( self, star_fname, bin_fname, patch_accepted )
        class(movie_stack), intent(inout) :: self
        class(string),      intent(in)    :: star_fname, bin_fname
        logical,            intent(in)    :: patch_accepted
        call self%model%write(star_fname, bin_fname, patch_accepted)
    end subroutine write_model

    ! the native pixels in a work pixel, an axis: the padded size over the work size
    pure function native_per_work( self ) result( ratio )
        class(movie_stack), intent(in) :: self
        real(dp) :: ratio(2)
        ratio = real(self%ldim_padded,dp)/real(self%ldim_work,dp)
    end function native_per_work

    ! the micrograph's pixels in a work pixel, an axis: the output size over the work size
    pure function mic_per_work( self ) result( ratio )
        class(movie_stack), intent(in) :: self
        real(dp) :: ratio(2)
        ratio = real(self%ldim_out,dp)/real(self%ldim_work,dp)
    end function mic_per_work

    ! the sampling of the sums
    pure real function get_smpd( self )
        class(movie_stack), intent(in) :: self
        get_smpd = self%smpd_scaled
    end function get_smpd

    pure real function get_patch_bid( self )
        class(movie_stack), intent(in) :: self
        get_patch_bid = self%patch_bid
    end function get_patch_bid

    ! BENCHMARK RECORD: the movie's part of the record its iterator writes

    subroutine write_bench_context( self, fnr, prefix )
        class(movie_stack), intent(in) :: self
        integer,            intent(in) :: fnr
        character(len=*),   intent(in) :: prefix
        integer :: i
        write(fnr,'(a,i0)')      prefix//' frames                      : ', self%nframes
        write(fnr,'(a,i0,a,i0)') prefix//' native size                 : ', self%ldim(1), ' x ', self%ldim(2)
        write(fnr,'(a,i0,a,i0)') prefix//' padded size                 : ', self%ldim_padded(1), ' x ', self%ldim_padded(2)
        write(fnr,'(a,i0,a,i0)') prefix//' work size                   : ', self%ldim_work(1), ' x ', self%ldim_work(2)
        write(fnr,'(a,i0,a,i0)') prefix//' output size                 : ', self%ldim_out(1), ' x ', self%ldim_out(2)
        write(fnr,'(a,i0,a,i0)') prefix//' micrograph size             : ', self%ldim_mic(1), ' x ', self%ldim_mic(2)
        write(fnr,'(a,i0)')      prefix//' native frames a batch       : ', self%nframes_batch
        write(fnr,'(a,i0)')      prefix//' transforms, padded size     : ', self%ntransforms(AT_PADDED)
        write(fnr,'(a,i0)')      prefix//' transforms, work size       : ', self%ntransforms(AT_WORK)
        write(fnr,'(a,i0)')      prefix//' transforms, output size     : ', self%ntransforms(AT_OUT)
        do i = 1,NALIGN_COUNTS
            write(fnr,'(a,i0)')  prefix//' global '//trim(ALIGN_COUNT_LABELS(i))//' : ', self%bench%counts_global(i)
        enddo
        write(fnr,'(a,i0)')      prefix//' patches searched            : ', self%bench%npatches_searched
        do i = 1,NALIGN_COUNTS
            write(fnr,'(a,i0)')  prefix//' patch '//trim(ALIGN_COUNT_LABELS(i))//' : ', self%bench%counts_patch(i)
        enddo
    end subroutine write_bench_context

    ! rt_sum is what the written steps add up to
    subroutine write_bench_timings( self, fnr, prefix, rt_sum )
        class(movie_stack), intent(in)  :: self
        integer,            intent(in)  :: fnr
        character(len=*),   intent(in)  :: prefix
        real(dp),           intent(out) :: rt_sum
        integer :: i
        write(fnr,'(a,1x,f0.3)') prefix//' header and dimensions       :', self%bench%rt_header
        write(fnr,'(a,1x,f0.3)') prefix//' frame allocation            :', self%bench%rt_alloc
        write(fnr,'(a,1x,f0.3)') prefix//' frame reading               :', self%bench%rt_read
        write(fnr,'(a,1x,f0.3)') prefix//' EER decoding                :', self%bench%rt_decode
        write(fnr,'(a,1x,f0.3)') prefix//' gain correction             :', self%bench%rt_gain
        write(fnr,'(a,1x,f0.3)') prefix//' outlier curation            :', self%bench%rt_cure
        write(fnr,'(a,1x,f0.3)') prefix//' transform and crop          :', self%bench%rt_crop
        write(fnr,'(a,1x,f0.3)') prefix//' motion model setup          :', self%bench%rt_model
        do i = 1,NALIGN_STEPS
            write(fnr,'(a,1x,f0.3)') prefix//' global '//ALIGN_STEP_LABELS(i)//' :', self%bench%rt_global_steps(i)
        enddo
        write(fnr,'(a,1x,f0.3)') prefix//' global search, other        :', self%bench%rt_global - sum(self%bench%rt_global_steps)
        write(fnr,'(a,1x,f0.3)') prefix//' frame shift                 :', self%bench%rt_shift
        write(fnr,'(a,1x,f0.3)') prefix//' frames to real space        :', self%bench%rt_real
        write(fnr,'(a,1x,f0.3)') prefix//' patch search                :', self%bench%rt_patch_search
        write(fnr,'(a,1x,f0.3)') prefix//' patch polynomial fit        :', self%bench%rt_patch_fit
        write(fnr,'(a,1x,f0.3)') prefix//' patch plot                  :', self%bench%rt_patch_plot
        write(fnr,'(a,1x,f0.3)') prefix//' sum for the CTF             :', self%bench%rt_forctf
        write(fnr,'(a,1x,f0.3)') prefix//' dose weighting              :', self%bench%rt_dose
        write(fnr,'(a,1x,f0.3)') prefix//' weighted sum                :', self%bench%rt_mic
        rt_sum = self%bench%rt_header + self%bench%rt_alloc + self%bench%rt_read + self%bench%rt_decode + self%bench%rt_gain + self%bench%rt_cure + self%bench%rt_crop + &
            &self%bench%rt_model + self%bench%rt_global + self%bench%rt_shift + self%bench%rt_real + self%bench%rt_patch_search + self%bench%rt_patch_fit + &
            &self%bench%rt_patch_plot + self%bench%rt_forctf + self%bench%rt_dose + self%bench%rt_mic
    end subroutine write_bench_timings

    ! the seconds of the patch search's steps, summed over the movie's tries: parts of the timings' patch search
    subroutine write_bench_patch_steps( self, fnr, prefix )
        class(movie_stack), intent(in) :: self
        integer,            intent(in) :: fnr
        character(len=*),   intent(in) :: prefix
        integer :: i
        if( self%bench%npatches_searched == 0 ) return
        do i = 1,NALIGN_STEPS
            write(fnr,'(a,1x,f0.3)') prefix//' patch '//ALIGN_STEP_LABELS(i)//'  :', self%bench%rt_patch_steps(i)
        enddo
        write(fnr,'(a,1x,f0.3)') prefix//' patch search, other         :', self%bench%rt_patch_search - sum(self%bench%rt_patch_steps)
    end subroutine write_bench_patch_steps

    ! Releases the arrays and the objects. The sizes and the benchmark record stay until the next new, for the
    ! iterator that writes them after the release it times; the bound of a batch is a setting
    subroutine kill( self )
        class(movie_stack), intent(inout) :: self
        if( allocated(self%spectra)      ) deallocate(self%spectra)
        if( allocated(self%frames)       ) deallocate(self%frames)
        if( allocated(self%shifts)       ) deallocate(self%shifts)
        if( allocated(self%frameweights) ) deallocate(self%frameweights)
        if( allocated(self%pos_outliers) ) deallocate(self%pos_outliers)
        if( allocated(self%patches) )then
            call self%patches%kill
            deallocate(self%patches)
        endif
        if( allocated(self%model) )then
            call self%model%kill
            deallocate(self%model)
        endif
        self%p_ptr => null()
    end subroutine kill

end module simple_movie_stack
