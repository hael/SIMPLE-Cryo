!@descr: unit tests for binary-model fallback and initialization in simple_particle_extractor, and the planted movie's particles through its motion model
submodule (simple_particle_extractor) simple_particle_extractor_tester
use simple_parameters,     only: parameters
use simple_test_utils,     only: assert_true, assert_false, assert_int
use simple_forked_process, only: forked_process, FORK_STATUS_FAILED
use simple_cmdline,        only: cmdline
implicit none

! extraction from the frames of a micrograph motion corrected under another convention, which must stop
type, extends(forked_process) :: convention_extract
    type(ori)                  :: omic
    class(parameters), pointer :: params => null()
  contains
    procedure :: execute => extract_other_convention
end type convention_extract

contains

    module subroutine run_all_particle_extractor_tests()
        integer :: saved_log, scratch_log
        write(*,'(A)') '**** running all particle extractor tests ****'
        saved_log = logfhandle
        open(newunit=scratch_log, status='scratch', action='write')
        logfhandle = scratch_log
        call test_missing_motion_model()
        call test_init_mic_selects_micrograph_mode()
        call test_binary_model_constructors()
        call test_particle_frame_cache()
        call test_movie_outlier_curation()
        call test_round_trip_particles()
        call test_round_trip_native()
        call test_native_box()
        call test_saved_sizes_replayed()
        call test_frame_weights_of_the_field()
        call test_unreadable_model_stops()
        call test_mic_windows_team()
        logfhandle = saved_log
        close(scratch_log)
    end subroutine run_all_particle_extractor_tests

    subroutine test_movie_outlier_curation()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        class(ptcl_extractor), allocatable :: extractor
        logical :: gain_only, combined, flat_gain_only, flat_combined, no_gain, non_eer, clean_gain
        !$ integer :: saved_omp
        write(*,'(A)') 'test_movie_outlier_curation'
        !$ saved_omp = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        allocate(extractor)
        call movie_outlier_curation_cases(extractor, gain_only, combined, flat_gain_only, flat_combined,&
            &no_gain, non_eer, clean_gain)
        call assert_true(gain_only, 'movie curation repairs EER gain defects with no saved outliers')
        call assert_true(combined, 'movie curation repairs statistical and gain defects including saved overlap')
        call assert_true(flat_gain_only, 'gain-only repair survives constant frame-sum statistics')
        call assert_true(flat_combined, 'statistical curation still repairs gain defects with a constant frame sum')
        call assert_true(no_gain, 'no-gain movie curation leaves frames unchanged with no saved outliers')
        call assert_true(non_eer, 'non-EER movie curation leaves frames unchanged with no saved outliers')
        call assert_true(clean_gain, 'clean EER gain does not enable statistical re-detection without saved outliers')
        deallocate(extractor)
        !$ call omp_set_num_threads(saved_omp)
    end subroutine test_movie_outlier_curation

    ! the post-gain step of init_mov on seven cases, without an EER decoder fixture
    subroutine movie_outlier_curation_cases( self, gain_only, combined, flat_gain_only, flat_combined,&
        &no_gain, non_eer, clean_gain )
        class(ptcl_extractor), intent(inout) :: self
        logical,               intent(out)   :: gain_only, combined, flat_gain_only, flat_combined, no_gain, non_eer, clean_gain
        integer, parameter :: NX=32, NY=32, NFR=2, GX=13, GY=16, HX=24, HY=16
        real    :: pixels(NX,NY,1), expected(NX,NY,NFR), gain_pixels(NX,NY,1)
        integer :: icase, iframe, i, j
        logical :: checks(7)
        checks = .true.
        do icase = 1,size(checks)
            call self%kill
            self%ldim    = [NX,NY,1]
            self%nframes = NFR
            self%l_eer   = icase /= 6
            self%l_gain  = icase /= 5
            if( icase == 2 .or. icase == 4 )then
                self%nhotpix = 1
                allocate(self%hotpix_coords(2,1))
                self%hotpix_coords(:,1) = [GX,GY]
            endif
            gain_pixels = 1.
            if( icase /= 7 ) gain_pixels(GX,GY,1) = 0.
            call self%gain%new(self%ldim, 1., wthreads=.false.)
            call self%gain%set_rmat(gain_pixels, .false.)
            allocate(self%frames(NFR))
            do iframe = 1,NFR
                do j = 1,NY
                    do i = 1,NX
                        pixels(i,j,1) = real(i+j+1)
                    enddo
                enddo
                ! Opposite frames have a constant zero sum but nonzero local medians.
                if( (icase == 3 .or. icase == 4) .and. iframe == 2 ) pixels = -pixels
                expected(:,:,iframe) = pixels(:,:,1)
                if( icase /= 7 ) pixels(GX,GY,1) = 0.
                if( icase == 2 .or. icase == 7 ) pixels(HX,HY,1) = 100000.
                if( icase >= 5 ) expected(:,:,iframe) = pixels(:,:,1)
                call self%frames(iframe)%new(self%ldim, 1., wthreads=.false.)
                call self%frames(iframe)%set_rmat(pixels, .false.)
            enddo
            call self%cure_movie_outliers
            ! Removing the center of a linear ramp leaves symmetric pairs with the same median.
            do iframe = 1,NFR
                do j = 1,NY
                    do i = 1,NX
                        checks(icase) = checks(icase) .and.&
                            &abs(self%frames(iframe)%get([i,j,1]) - expected(i,j,iframe)) < 1.e-5
                    enddo
                enddo
            enddo
        enddo
        call self%kill
        gain_only      = checks(1)
        combined       = checks(2)
        flat_gain_only = checks(3)
        flat_combined  = checks(4)
        no_gain        = checks(5)
        non_eer        = checks(6)
        clean_gain     = checks(7)
    end subroutine movie_outlier_curation_cases

    subroutine test_missing_motion_model()
        character(len=*),      parameter           :: MISSING_MODEL = 'tmp_particle_extractor_missing.mmodel'
        class(ptcl_extractor), allocatable         :: extractor
        class(parameters),     allocatable, target :: params
        type(ori) :: omic
        write(*,'(A)') 'test_missing_motion_model'
        allocate(extractor, params)
        call omic%new(is_ptcl=.false.)
        params%box = 8
        params%pcontrast = 'black'
        call extractor%init_mov(omic, params)
        call assert_micrograph_state(extractor, 8, .true.)
        ! A legacy sidecar entry must not revive the retired metadata reader.
        call omic%set('mc_starfile', 'tmp_particle_extractor_unused.star')
        call omic%set('mcmodel', '')
        params%box = 12
        params%pcontrast = 'white'
        call extractor%init_mov(omic, params)
        call assert_micrograph_state(extractor, 12, .false.)
        call assert_false(file_exists(MISSING_MODEL), 'the missing-model fixture path does not exist')
        if( .not.file_exists(MISSING_MODEL) )then
            call omic%set('mcmodel', MISSING_MODEL)
            call extractor%init_mov(omic, params)
            call assert_micrograph_state(extractor, 12, .false.)
        endif
        call extractor%kill()
        call omic%kill()
    end subroutine test_missing_motion_model

    subroutine test_init_mic_selects_micrograph_mode()
        class(ptcl_extractor), allocatable :: extractor
        logical,               allocatable :: mask(:,:,:)
        write(*,'(A)') 'test_init_mic_selects_micrograph_mode'
        allocate(extractor)
        call extractor%get_particle_mask(mask)
        call assert_false(allocated(mask), 'an uninitialized extractor returns an unallocated mask')
        call extractor%init_mic(8, .false.)
        call assert_micrograph_state(extractor, 8, .false.)
        call extractor%get_particle_mask(mask)
        call assert_true(allocated(mask), 'direct micrograph initialization returns an allocated mask')
        if( allocated(mask) )then
            mask = .false.
            call extractor%get_particle_mask(mask)
            call assert_true(any(mask), 'changing a returned mask does not modify the private normalization mask')
        endif
        call extractor%init_mic(12, .true.)
        call assert_micrograph_state(extractor, 12, .true.)
        call extractor%init_mic(6, .false.)
        call assert_micrograph_state(extractor, 6, .false.)
        call extractor%kill()
        call extractor%kill()
        call extractor%get_particle_mask(mask)
        call assert_false(allocated(mask), 'a killed extractor clears a previously allocated output mask')
        call assert_false(extractor%does_exist(), 'repeated kill leaves the extractor inactive')
        call assert_int(0, extractor%get_nframes(), 'repeated kill leaves no movie frames')
        call assert_int(0, extractor%get_box(), 'repeated kill clears the particle box')
        call extractor%init_mic(8, .true.)
        call assert_micrograph_state(extractor, 8, .true.)
        call extractor%kill()
    end subroutine test_init_mic_selects_micrograph_mode

    subroutine test_binary_model_constructors()
        use simple_test_utils, only: assert_real
        !$ use omp_lib,        only: omp_get_max_threads, omp_set_num_threads
        integer, parameter :: NX           = 48, NY = 40, NFR = 3, BOX_TEST = 8, REF_FRAME = 2
        integer, parameter :: DRIFT(2,NFR) = reshape([0,0,2,-1,-1,2], [2,NFR])
        real,    parameter :: PIXEL_SIZE   = 1.5, DOSE = 6., FRAME_WEIGHTS(NFR) = [0.25,0.5,0.25]
        ! a measured curve with windows at fractions 1 and 2, centres 3 and 9 e/A^2; fraction 3 at 15 continues
        ! the window-2 values along the line slopes beta = 5 A^2 and gamma = 0.03 per e/A^2
        real(dp), parameter :: CURVE_C(NFR) = [1._dp, 0.8_dp, 0.8_dp*exp(-0.18_dp)], CURVE_B(NFR) = [0._dp, 40._dp, 70._dp]
        type(dose_curve) :: curve
        ! Allow single-precision I/O, FFTs and background normalization roundoff.
        real,                  parameter           :: PIXEL_TOL = 1024. * epsilon(1.)
        class(ptcl_extractor), allocatable         :: extractor, mic_extractor
        class(parameters),     allocatable, target :: params
        class(motion_model),   allocatable         :: model
        class(image),          pointer             :: frames(:)
        type(image),           allocatable         :: actual(:), expected(:)
        integer,               allocatable         :: pinds(:)
        type(image)  :: gain_image, truth_image
        type(ori)    :: omic
        type(string) :: movie, gain, model_file, star_file
        real         :: pixels(NX,NY,1), gain_pixels(NX,NY,1), vmin, vmax, vmean, vsdev
        real(dp)     :: omega(2), frequency(2), critical_dose(2), dw(2,NFR), weights(NFR), phase(2), pi
        integer      :: coords(2,1), shift(2), i, j, iframe, imode
        !$ integer :: saved_omp
        character(len=96) :: message
        write(*,'(A)') 'test_binary_model_constructors'
        !$ saved_omp = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        allocate(extractor, mic_extractor, params, model, frames(NFR), actual(1), expected(1), pinds(1))
        movie = 'tmp_particle_extractor_movie.mrc'
        gain = 'tmp_particle_extractor_gain.mrc'
        model_file = 'tmp_particle_extractor_model.bin'
        star_file = 'tmp_particle_extractor_model.star'
        pi = acos(-1._dp)
        omega = 2._dp*pi*[4._dp/real(NX,dp), 7._dp/real(NY,dp)]
        frequency = omega / (2._dp*pi*real(PIXEL_SIZE,dp))
        do i = 1,NX
            gain_pixels(i,:,1) = 1. + real(i*i)/1024.
        enddo
        call gain_image%new([NX,NY,1], PIXEL_SIZE, wthreads=.false.)
        call gain_image%set_rmat(gain_pixels, .false.)
        call gain_image%write(gain, del_if_exists=.true.)
        do iframe = 1,NFR
            do j = 1,NY
                do i = 1,NX
                    pixels(i,j,1) = real(sin(omega(1)*real(i-1,dp) + 0.3_dp*iframe) + &
                        &0.7_dp*cos(omega(2)*real(j-1,dp) - 0.2_dp*iframe)) / gain_pixels(NX-i+1,j,1)
                enddo
            enddo
            call frames(iframe)%new([NX,NY,1], PIXEL_SIZE, wthreads=.false.)
            call frames(iframe)%set_rmat(pixels, .false.)
            call frames(iframe)%write(movie, iframe, del_if_exists=(iframe == 1))
        enddo
        params%box = BOX_TEST
        params%pcontrast = 'white'
        params%tof = NFR
        params%flipgain = 'x'
        params%fraction_dose_target = DOSE
        params%total_dose = real(NFR)*DOSE
        params%eer_upsampling = 1
        call model%new(params, movie, [NX,NY], PIXEL_SIZE, NFR, [NX,NY], [NX,NY], [NX,NY], [NX,NY], PIXEL_SIZE, NFR, REF_FRAME, 300., DOSE, 0, gain=gain)
        call model%set_drift_offsets(real(DRIFT(1,:)), real(DRIFT(2,:)))
        call model%set_frameweights(FRAME_WEIGHTS)
        ! The constructor, not the saved DW flag or live flip parameter, selects preparation.
        model%dw = .false.
        call model%write(star_file, model_file, .false.)
        call del_file(star_file)
        params%flipgain = 'no'
        call omic%new(is_ptcl=.false.)
        call omic%set('mcmodel', model_file)
        call assert_false(file_exists(star_file), 'valid-model extraction needs no STAR sidecar')
        coords(:,1) = [20,16]
        pinds = 1
        call actual(1)%new([BOX_TEST,BOX_TEST,1], PIXEL_SIZE, wthreads=.false.)
        call expected(1)%new([BOX_TEST,BOX_TEST,1], PIXEL_SIZE, wthreads=.false.)
        call truth_image%new([NX,NY,1], PIXEL_SIZE, wthreads=.false.)
        call mic_extractor%init_mic(BOX_TEST, .false.)
        call curve%new(2, 300._dp, real(DOSE,dp), 20._dp, 4._dp, -40._dp, 5._dp, 0._dp, 0.03_dp)
        call curve%set_knot(1, 1, 1, 3._dp, CURVE_C(1), CURVE_B(1), .true.)
        call curve%set_knot(2, 2, 2, 9._dp, CURVE_C(2), CURVE_B(2), .true.)
        do imode = 1,3
            if( imode == 1 )then
                call extractor%init_model(omic, params)
                weights = 1._dp
                dw = 1._dp
            else if( imode == 2 )then
                call extractor%init_mov(omic, params)
                weights = real(FRAME_WEIGHTS,dp)
                ! Two sinusoidal Fourier modes: normalized dose weights in closed form.
                critical_dose = 0.245_dp*frequency**(-1.665_dp) + 2.81_dp
                do iframe = 1,NFR
                    dw(:,iframe) = exp(-real(iframe-1,dp)*real(DOSE,dp)/(2._dp*critical_dose))
                enddo
                do i = 1,size(dw,dim=1)
                    dw(i,:) = dw(i,:) / sqrt(sum(dw(i,:)**2))
                enddo
            else
                ! the measured curve replaces both the dose weights and the motion-correction frame weights
                call extractor%init_mov(omic, params, curve)
                weights = 1._dp
                do iframe = 1,NFR
                    dw(:,iframe) = CURVE_C(iframe) * exp(-CURVE_B(iframe) * frequency**2 / 4._dp)
                enddo
                do i = 1,size(dw,dim=1)
                    dw(i,:) = dw(i,:) / sqrt(sum(dw(i,:)**2))
                enddo
            endif
            call assert_true(extractor%does_exist(), 'both binary-model constructors complete initialization')
            call assert_false(extractor%has_particle_frames([1,NFR], 1), 'both constructors invalidate cached particles')
            call assert_true(extractor%from_model(), 'both constructors retain binary-model metadata')
            call assert_true(extractor%from_mov() .eqv. (imode >= 2), 'constructors retain distinct extraction modes')
            call assert_int(NFR, extractor%get_nframes(), 'both constructors copy the model frame count')
            call assert_dose_weighting_report(extractor, imode >= 2, .false.)
            pixels = 0.
            do iframe = 1,NFR
                shift = DRIFT(:,iframe) - DRIFT(:,REF_FRAME)
                do j = 1,NY
                    do i = 1,NX
                        phase = omega*real([i-1,j-1]-shift,dp) + [0.3_dp,-0.2_dp]*iframe
                        pixels(i,j,1) = pixels(i,j,1) + real(weights(iframe) * &
                            &(dw(1,iframe)*sin(phase(1)) + 0.7_dp*dw(2,iframe)*cos(phase(2))))
                    enddo
                enddo
            enddo
            call truth_image%set_rmat(pixels, .false.)
            ! Share only the downstream normalization, not movie preparation or motion evaluation.
            call mic_extractor%extract_particles_from_mic(truth_image, pinds, coords, expected, vmin, vmax, vmean, vsdev)
            if( imode == 1 )then
                call extractor%extract_all_particles_frames(coords, [1,NFR])
                call extractor%generate_cumulative_particles_stack(1, actual, [1,NFR], vmin, vmax, vmean, vsdev)
            else
                call extractor%extract_particles(pinds, coords, actual, vmin, vmax, vmean, vsdev)
            endif
            write(message,'(A,I0)') 'gain, drift reference and weighting match analytic particles for constructor ',imode
            call assert_real(0., maxval(abs(actual(1)%get_rmat()-expected(1)%get_rmat())), PIXEL_TOL, trim(message))
        enddo
        call check_convention_refused()
        model%dw = .true.
        call model%write(star_file, model_file, .false.)
        call del_file(star_file)
        do imode = 1,2
            if( imode == 1 )then
                call extractor%init_model(omic, params)
            else
                call extractor%init_mov(omic, params)
            endif
            call assert_dose_weighting_report(extractor, imode == 2, .true.)
            call extractor%extract_all_particles_frames(coords, [1,NFR])
            call extractor%init_mic(BOX_TEST, imode == 2)
            call assert_micrograph_state(extractor, BOX_TEST, imode == 2)
            call mic_extractor%init_mic(BOX_TEST, imode == 2)
            call mic_extractor%extract_particles_from_mic(truth_image, pinds, coords, expected, vmin, vmax, vmean, vsdev)
            call extractor%extract_particles_from_mic(truth_image, pinds, coords, actual, vmin, vmax, vmean, vsdev)
            write(message,'(A,I0)') 'reused micrograph extractor matches fresh initialization after constructor ',imode
            call assert_real(0., maxval(abs(actual(1)%get_rmat()-expected(1)%get_rmat())), PIXEL_TOL, trim(message))
        enddo
        call extractor%kill()
        call assert_dose_weighting_report(extractor, .false.)
        call mic_extractor%kill()
        call curve%kill()
        call model%kill()
        call omic%kill()
        call gain_image%kill()
        call truth_image%kill()
        call actual(1)%kill()
        call expected(1)%kill()
        do iframe = 1,NFR
            call frames(iframe)%kill()
        enddo
        deallocate(frames)
        call del_file(movie)
        call del_file(gain)
        call del_file(model_file)
        !$ call omp_set_num_threads(saved_omp)

    contains

        ! intg registered to frame 1 (mcconvention first or relion) cannot be extracted from the frames
        subroutine check_convention_refused()
            type(convention_extract) :: child
            child%omic = omic
            call child%omic%set('mcconvention', 'first')
            child%params => params
            call child%start(name=string('EXTRACT_CONVENTION_FIRST'))
            call child%await_final_status()
            call assert_int(FORK_STATUS_FAILED, child%status(), 'extraction from frames stops under mcconvention=first')
            call child%destroy
        end subroutine check_convention_refused

    end subroutine test_binary_model_constructors

    subroutine extract_other_convention( self, cline )
        class(convention_extract), intent(inout) :: self
        class(cmdline),            intent(inout) :: cline
        class(ptcl_extractor), allocatable :: extractor
        allocate(extractor)
        call extractor%init_mov(self%omic, self%params)
    end subroutine extract_other_convention

    subroutine test_particle_frame_cache()
        use simple_test_utils, only: assert_real
        !$ use omp_lib,        only: omp_get_max_threads, omp_set_num_threads
        integer,               parameter           :: NX               = 48, NY = 40, NFR = 3, REF_FRAME = 2, NPTCLS = 2
        integer,               parameter           :: BOXES(3)         = [8,10,10]
        real,                  parameter           :: SAMPLINGS(3)     = [1.5,1.5,2.0], PIXEL_TOL = 1024. * epsilon(1.)
        integer,               parameter           :: COORDS(2,NPTCLS) = reshape([10,10,24,19], [2,NPTCLS])
        class(ptcl_extractor), allocatable         :: extractor, other, mic_extractor
        class(parameters),     allocatable, target :: params
        class(motion_model),   allocatable         :: model
        class(image),          pointer             :: frames(:)
        type(image),           allocatable         :: actual(:), expected(:)
        type(image)  :: truth_image
        type(ori)    :: omic, missing_model
        type(string) :: movie, model_file, star_file
        real         :: movie_pixels(NX,NY,1,NFR), vmin, vmax, vmean, vsdev
        integer      :: i, j, iframe, icase
        !$ integer :: saved_omp
        write(*,'(A)') 'test_particle_frame_cache'
        !$ saved_omp = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        allocate(extractor, other, mic_extractor, params, model, frames(NFR), actual(NPTCLS), expected(NPTCLS))
        movie = 'tmp_particle_frame_cache.mrc'
        model_file = 'tmp_particle_frame_cache.mmodel'
        star_file = 'tmp_particle_frame_cache.star'
        call omic%new(is_ptcl=.false.)
        call omic%set('mcmodel', model_file)
        call missing_model%new(is_ptcl=.false.)
        params%pcontrast = 'white'
        params%tof = NFR
        params%flipgain = 'no'
        params%fraction_dose_target = 0.
        params%total_dose = 0.
        params%eer_upsampling = 1
        do iframe = 1,NFR
            do j = 1,NY
                do i = 1,NX
                    movie_pixels(i,j,1,iframe) = sin(0.3*real(i)+0.2*real(iframe)) + &
                        &0.7*cos(0.5*real(j)-0.4*real(iframe))
                enddo
            enddo
        enddo
        call assert_false(extractor%has_particle_frames([1,NFR], 1), 'a new extractor has no particle-frame cache')
        ! Change box size, then sampling alone, while preserving frame bounds and particle count.
        do icase = 1,size(BOXES)
            params%box = BOXES(icase)
            do iframe = 1,NFR
                call frames(iframe)%new([NX,NY,1], SAMPLINGS(icase), wthreads=.false.)
                call frames(iframe)%set_rmat(movie_pixels(:,:,:,iframe), .false.)
                call frames(iframe)%write(movie, iframe, del_if_exists=(iframe == 1))
            enddo
            call model%new(params, movie, [NX,NY], SAMPLINGS(icase), NFR, [NX,NY], [NX,NY], [NX,NY], [NX,NY], SAMPLINGS(icase), NFR, REF_FRAME, 300., 0., 0)
            call model%write(star_file, model_file, .false.)
            call del_file(star_file)
            call extractor%init_model(omic, params)
            call assert_false(extractor%has_particle_frames([1,NFR], 1), 'model initialization clears the previous cache')
            do i = 1,NPTCLS
                call actual(i)%new([params%box,params%box,1], SAMPLINGS(icase), wthreads=.false.)
                call expected(i)%new([params%box,params%box,1], SAMPLINGS(icase), wthreads=.false.)
            enddo
            call truth_image%new([NX,NY,1], SAMPLINGS(icase), wthreads=.false.)
            call mic_extractor%init_mic(params%box, .false.)
            call extractor%extract_all_particles_frames(COORDS, [1,NFR])
            call assert_true(extractor%has_particle_frames([1,NFR], NPTCLS), 'extraction populates the requested cache')
            call check_cached_sum([1,NFR], NPTCLS)
            if( icase == 1 )then
                ! Matching cache shapes must not let one extractor overwrite or destroy another's pixels.
                call other%init_model(omic, params)
                call other%extract_all_particles_frames(COORDS+3, [1,NFR])
                call check_cached_sum([1,NFR], NPTCLS)
                call other%kill()
                call other%kill()
                call assert_false(other%has_particle_frames([1,NFR], 1), 'repeated kill leaves no cache')
                call check_cached_sum([1,NFR], NPTCLS)
                call extractor%extract_all_particles_frames(COORDS(:,1:1), [2,NFR])
                call assert_true(extractor%has_particle_frames([2,NFR], 1), 'a partial cache keeps its actual lower bound')
                call assert_true(extractor%has_particle_frames([2,2], 1), 'a single cached frame is a valid interval')
                call assert_false(extractor%has_particle_frames([1,NFR], 1), 'movie bounds do not imply cached bounds')
                call assert_false(extractor%has_particle_frames([2,NFR+1], 1), 'frames above the cached interval are invalid')
                call assert_false(extractor%has_particle_frames([3,2], 1), 'reversed cached bounds are invalid')
                call assert_false(extractor%has_particle_frames([2,NFR], 0), 'an empty particle request is invalid')
                call assert_false(extractor%has_particle_frames([2,NFR], NPTCLS), 'a smaller extraction drops old particles')
                call check_cached_sum([2,NFR], 1)
                call check_cached_sum([2,2], 1)
                call extractor%extract_all_particles_frames(COORDS(:,1:1), [2,2])
                call assert_false(extractor%has_particle_frames([2,NFR], 1), 'a movie frame above the cache is invalid')
                call check_cached_sum([2,2], 1)
                call extractor%extract_all_particles_frames(COORDS, [1,NFR])
            endif
        enddo
        call check_direct_sums
        call extractor%init_mic(params%box, .false.)
        call assert_micrograph_state(extractor, params%box, .false.)
        call extractor%init_model(omic, params)
        call extractor%extract_all_particles_frames(COORDS, [1,NFR])
        call extractor%init_mov(missing_model, params)
        call assert_false(extractor%has_particle_frames([1,NFR], 1), 'movie fallback clears the cache')
        call extractor%kill()
        call mic_extractor%kill()
        call model%kill()
        call omic%kill()
        call missing_model%kill()
        call truth_image%kill()
        do i = 1,NPTCLS
            call actual(i)%kill()
            call expected(i)%kill()
        enddo
        do iframe = 1,NFR
            call frames(iframe)%kill()
        enddo
        deallocate(frames)
        call del_file(movie)
        call del_file(model_file)
        !$ call omp_set_num_threads(saved_omp)
    contains
        subroutine check_cached_sum(ffromto, n)
            integer, intent(in) :: ffromto(2), n
            integer, allocatable :: pinds(:)
            integer :: iptcl
            ! Zero motion: sum the raw fixture pixels, sharing only downstream normalization.
            call truth_image%set_rmat(sum(movie_pixels(:,:,:,ffromto(1):ffromto(2)), dim=4), .false.)
            pinds = [(iptcl, iptcl=1,n)]
            call mic_extractor%extract_particles_from_mic(truth_image, pinds, COORDS, expected, vmin, vmax, vmean, vsdev)
            call extractor%generate_cumulative_particles_stack(n, actual, ffromto, vmin, vmax, vmean, vsdev)
            do iptcl = 1,n
                call assert_real(0., maxval(abs(actual(iptcl)%get_rmat()-expected(iptcl)%get_rmat())), PIXEL_TOL, &
                    &'cached particle sums match the current extractor and requested interval')
            enddo
        end subroutine check_cached_sum

        subroutine check_direct_sums()
            use simple_rnd, only: seed_rnd_fixed, get_rnd_state, put_rnd_state
            integer,     parameter   :: RANGES(2,2)           = reshape([1,2,2,3], [2,2])
            integer,     parameter   :: EDGE_COORDS(2,NPTCLS) = reshape([0,0,24,19], [2,NPTCLS])
            type(image), allocatable :: direct(:)
            integer,     allocatable :: saved_seed(:), pinds(:)
            real    :: stats(4,2), cached_stats(4)
            integer :: saved_calls, saved_nthr, interval, offset, i
            allocate(direct(2*NPTCLS))
            do i = 1,size(direct)
                call direct(i)%new([params%box,params%box,1], SAMPLINGS(size(SAMPLINGS)), wthreads=.false.)
            enddo
            saved_nthr = nthr_glob
            !$ nthr_glob = 3
            call other%init_model(omic, params)
            call get_rnd_state(saved_seed, saved_calls)
            call seed_rnd_fixed(419)
            call extractor%extract_all_particles_frames(EDGE_COORDS, [1,NFR])
            call seed_rnd_fixed(419)
            call other%extract_interval_sums(EDGE_COORDS, RANGES, direct, stats)
            call put_rnd_state(saved_seed, saved_calls)
            call assert_false(other%has_particle_frames([1,NFR], NPTCLS), 'direct sums leave no particle-frame cache')
            do interval = 1,2
                offset = (interval-1)*NPTCLS
                call extractor%generate_cumulative_particles_stack(NPTCLS, actual, RANGES(:,interval), &
                    &cached_stats(1), cached_stats(2), cached_stats(3), cached_stats(4))
                do i = 1,NPTCLS
                    call assert_real(0., maxval(abs(direct(offset+i)%get_rmat()-actual(i)%get_rmat())), PIXEL_TOL, &
                        &'overlapping sums reuse the same randomly padded particle frame')
                enddo
                call assert_real(0., maxval(abs(stats(:,interval)-cached_stats)), PIXEL_TOL, &
                    &'direct interval sums preserve stack statistics')
            enddo
            !$ call omp_set_num_threads(3)
            call other%extract_interval_sums(COORDS, RANGES, direct, stats)
            !$ call omp_set_num_threads(1)
            pinds = [(i, i=1,NPTCLS)]
            do interval = 1,2
                offset = (interval-1)*NPTCLS
                call truth_image%set_rmat(sum(movie_pixels(:,:,:,RANGES(1,interval):RANGES(2,interval)), dim=4), .false.)
                call mic_extractor%extract_particles_from_mic(truth_image, pinds, COORDS, &
                    &expected, vmin, vmax, vmean, vsdev)
                do i = 1,NPTCLS
                    call assert_real(0., maxval(abs(direct(offset+i)%get_rmat()-expected(i)%get_rmat())), PIXEL_TOL, &
                        &'parallel direct sums match separately summed fixture pixels')
                enddo
            enddo
            call other%kill
            nthr_glob = saved_nthr
            do i = 1,size(direct)
                call direct(i)%kill
            enddo
        end subroutine check_direct_sums
    end subroutine test_particle_frame_cache

    ! The planted movie's motion as a model holds it, in native pixels with patch centres that are no whole pixels
    subroutine planted_model( movie, model, params, movie_file, padded, work, out, mic )
        use simple_test_motion_fixture, only: planted_movie
        class(planted_movie),      intent(in)    :: movie
        class(motion_model),       intent(inout) :: model
        class(parameters), target, intent(in)    :: params
        class(string),             intent(in)    :: movie_file
        integer,                   intent(in)    :: padded(2), work(2), out(2), mic(2)
        integer, parameter   :: NPATCH(2) = [3,3]
        real,    allocatable :: drift(:,:), local_x(:,:,:), local_y(:,:,:), coords(:,:,:), bounds(:,:,:,:)
        real(dp) :: place(2), d(2)
        integer  :: nframes, iframe, i, j
        nframes = movie%get_nframes()
        call model%new(params, movie_file, movie%get_ldim(), 1., nframes, padded, work, out, mic, 1./movie%get_scale(), &
            &nframes, movie%get_fixed_frame(), 300., 0., 0)
        call model%add_patches(NPATCH(1), NPATCH(2))
        allocate(drift(nframes,2), local_x(nframes,NPATCH(1),NPATCH(2)), local_y(nframes,NPATCH(1),NPATCH(2)), &
            &coords(NPATCH(1),NPATCH(2),2), bounds(NPATCH(1),NPATCH(2),2,2))
        do j = 1,NPATCH(2)
            do i = 1,NPATCH(1)
                ! centres at a sixth, a half and five sixths of the native field
                coords(i,j,:)   = real(1._dp + real(2*[i,j]-1,dp)/6._dp*real(movie%get_ldim()-1,dp))
                bounds(i,j,:,1) = coords(i,j,:) - 60.25
                bounds(i,j,:,2) = coords(i,j,:) + 60.25
            end do
        end do
        do iframe = 1,nframes
            drift(iframe,:) = real(movie%drift(iframe))
            do j = 1,NPATCH(2)
                do i = 1,NPATCH(1)
                    place = real(coords(i,j,:),dp)
                    d     = movie%local(place(1), place(2), iframe) - movie%local(place(1), place(2), 1)
                    local_x(iframe,i,j) = real(d(1))
                    local_y(iframe,i,j) = real(d(2))
                end do
            end do
        end do
        call model%set_patch_geometry(coords, bounds)
        call model%set_drift_offsets(drift(:,1), drift(:,2))
        call model%set_local_offsets(local_x, local_y)
        call model%refit_polynomial(1)
    end subroutine planted_model

    ! The largest difference, over the frames and the boxes whose corners are given counted from zero, between the
    ! shift the extractor holds for a box's centre and the planted drift and local motion there: a place and a
    ! displacement of the micrograph are native ones times the output size over the padded size that were planted
    function planted_shift_error( extractor, movie, coords, box, padded, out ) result( err )
        use simple_test_motion_fixture, only: planted_movie
        class(ptcl_extractor), intent(in) :: extractor
        class(planted_movie),  intent(in) :: movie
        integer,               intent(in) :: coords(:,:), box, padded(2), out(2)
        real     :: err, aniso(2)
        real(dp) :: ratio(2), centre(2), place(2), d(2)
        integer  :: iframe, i
        ratio = real(padded,dp)/real(out,dp)
        err   = 0.
        do i = 1,size(coords,2)
            centre = real(coords(:,i) + box/2,dp)
            place  = 1._dp + centre*ratio
            do iframe = 1,extractor%nframes
                call extractor%evaluate_local_shift(iframe, centre(1) + 1._dp, centre(2) + 1._dp, aniso)
                d   = (movie%drift(iframe) + movie%local(place(1), place(2), iframe))/ratio
                err = max(err, real(maxval(abs(real(extractor%isoshifts(:,iframe) + aniso,dp) - d))))
            end do
        end do
    end function planted_shift_error

    ! The planted movie and a model of its planted motion: four particles near the micrograph's corners, given
    ! as box corners, through the extractor's own entry. The shift of each in every frame is the planted one at
    ! the box's centre, converted on load; the particles are the scene at rest in their boxes
    subroutine test_round_trip_particles()
        use simple_test_motion_fixture, only: planted_movie
        use simple_test_utils,          only: assert_real
        !$ use omp_lib,                 only: omp_get_max_threads, omp_set_num_threads
        integer, parameter :: BOX_TEST = 24, INSET = 10, NPTCLS = 4
        ! A particle off its place by d pixels loses about 2 (pi f d)^2 of its correlation with the scene, f the
        ! scene's cycles a pixel: at 0.11 a pixel, the middle of its band, the bound refuses 0.065 pixel
        real, parameter :: CORR_PLACED = 0.999
        ! a micrograph pixel, for what goes through single precision and a fit in double
        real,                  parameter           :: EXACT = 1.e-4
        class(ptcl_extractor), allocatable         :: extractor, mic_extractor
        class(parameters),     allocatable, target :: params
        class(motion_model),   allocatable         :: model
        type(image),           allocatable         :: actual(:), expected(:)
        integer,               allocatable         :: pinds(:)
        real,                  allocatable         :: vals(:,:,:), a(:,:,:), b(:,:,:)
        type(planted_movie) :: movie
        type(image)         :: frame
        type(ori)           :: omic
        type(string)        :: movie_file, model_file, star_file
        real(dp)            :: cx, cy
        real                :: vmin, vmax, vmean, vsdev, corr, smpd, centre(2), part(2)
        integer             :: coords(2,NPTCLS), ldim(2), padded(2), work(2), out(2), mic(2), nframes, iframe, i
        !$ integer :: saved_omp
        write(*,'(A)') 'test_round_trip_particles'
        !$ saved_omp = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        allocate(extractor, mic_extractor, params, model, actual(NPTCLS), expected(NPTCLS))
        call movie%new
        ldim    = movie%get_ldim()
        call movie%get_sizes(padded, work, out, mic)
        nframes = movie%get_nframes()
        smpd    = 1./movie%get_scale()
        movie_file = 'tmp_particle_extractor_round_trip.mrc'
        model_file = 'tmp_particle_extractor_round_trip.mmodel'
        star_file  = 'tmp_particle_extractor_round_trip.star'
        allocate(vals(ldim(1),ldim(2),1))
        call frame%new([ldim(1),ldim(2),1], 1., wthreads=.false.)
        do iframe = 1,nframes
            call movie%frame(iframe, 0._dp, .true., [1._dp,1._dp], vals(:,:,1))
            call frame%set_rmat(vals, .false.)
            call frame%write(movie_file, iframe, del_if_exists=(iframe == 1))
        end do
        call frame%kill
        params%box                  = BOX_TEST
        params%pcontrast            = 'white'
        params%tof                  = nframes
        params%flipgain             = 'no'
        params%fraction_dose_target = 0.
        params%total_dose           = 0.
        params%eer_upsampling       = 1
        call planted_model(movie, model, params, movie_file, padded, work, out, mic)
        call model%write(star_file, model_file, .true.)
        call del_file(star_file)
        call omic%new(is_ptcl=.false.)
        call omic%set('mcmodel', model_file)
        ! box corners, counted from zero as a project holds them
        coords(:,1) = [INSET, INSET]
        coords(:,2) = [mic(1) - BOX_TEST - INSET, INSET]
        coords(:,3) = [INSET, mic(2) - BOX_TEST - INSET]
        coords(:,4) = [mic(1) - BOX_TEST - INSET, mic(2) - BOX_TEST - INSET]
        pinds = [(i, i=1,NPTCLS)]
        call extractor%init_mov(omic, params)
        call assert_true(extractor%from_mov() .and. extractor%l_poly, 'the particles are extracted from the frames through the patch model')
        call assert_real(smpd, extractor%smpd_out, 0., 'at the micrograph''s nominal sampling')
        call assert_true(extractor%get_box() == BOX_TEST .and. all(extractor%ldim_sc(1:2) == out), &
            &'in the given box, from frames of the output size')
        do i = 1,NPTCLS
            call extractor%centre_on_frames(coords(:,i), centre, part, cx, cy)
            call assert_true(all(centre == real(coords(:,i) + BOX_TEST/2)) .and. all(part == 0.), &
                &'a box''s centre on the micrograph''s grid is its corner plus half the box, a whole pixel')
            call assert_true(cx == real(coords(1,i) + BOX_TEST/2 + 1,dp) .and. cy == real(coords(2,i) + BOX_TEST/2 + 1,dp), &
                &'the motion is read at that centre, counted from one')
        end do
        call assert_real(0., planted_shift_error(extractor, movie, coords, BOX_TEST, padded, out), EXACT, &
            &'a particle''s shift in a frame is the planted drift and local motion at its centre, in the micrograph''s pixels')
        do i = 1,NPTCLS
            call actual(i)%new([BOX_TEST,BOX_TEST,1], smpd, wthreads=.false.)
            call expected(i)%new([BOX_TEST,BOX_TEST,1], smpd, wthreads=.false.)
        end do
        deallocate(vals)
        allocate(vals(mic(1),mic(2),1))
        ! the micrograph's pixels are the output's: the padded size over the output size in native pixels each
        call movie%rest(real(padded,dp)/real(out,dp), vals(:,:,1))
        ! The scene's pixels of a box, its corner counted from zero, cut here and not by the extractor's window;
        ! only the normalisation after the cut is shared
        call mic_extractor%init_mic(BOX_TEST, .false.)
        call extractor%extract_particles(pinds, coords, actual, vmin, vmax, vmean, vsdev)
        do i = 1,NPTCLS
            call expected(i)%set_rmat(vals(coords(1,i)+1:coords(1,i)+BOX_TEST,coords(2,i)+1:coords(2,i)+BOX_TEST,:), .false.)
            call mic_extractor%post_process(expected(i))
            a    = actual(i)%get_rmat()
            b    = expected(i)%get_rmat()
            a    = a - sum(a)/real(size(a))
            b    = b - sum(b)/real(size(b))
            corr = sum(a*b)/sqrt(sum(a*a)*sum(b*b))
            call assert_true(corr > CORR_PLACED, 'a particle near a corner of the micrograph is the scene at rest in its box')
            call actual(i)%kill
            call expected(i)%kill
        end do
        call extractor%kill
        call mic_extractor%kill
        call model%kill
        call movie%kill
        call omic%kill
        call del_file(movie_file)
        call del_file(model_file)
        !$ call omp_set_num_threads(saved_omp)
    end subroutine test_round_trip_particles

    ! The same movie and model at the movie's own sampling. A box's centre on the micrograph's grid, counted from
    ! zero, is a place of the native field by the padded size over the output size an axis, and no whole pixel:
    ! the shifts are the planted native ones there and the particles the scene at rest, a native pixel a sample
    subroutine test_round_trip_native()
        use simple_test_motion_fixture, only: planted_movie
        use simple_test_utils,          only: assert_real
        !$ use omp_lib,                 only: omp_get_max_threads, omp_set_num_threads
        ! A box of 30 micrograph pixels of 1/0.72 native ones is 41.7 native pixels: 42, in a window of 48
        integer, parameter :: BOX_TEST = 30, BOX_NATIVE = 42, BOX_WINDOW = 48, INSET = 10, NPTCLS = 4
        ! A particle off its place by d pixels loses about 2 (pi f d)^2 of its correlation with the scene, f the
        ! scene's cycles a pixel: at 0.07 a native pixel, the middle of its band, the bound refuses 0.1 pixel
        real, parameter :: CORR_PLACED = 0.999
        ! a native pixel, for what goes through single precision and a fit in double
        real, parameter :: EXACT = 1.e-4
        ! a centre's part of a pixel stays this far from a whole one: a rounded centre is off by more than the bound sees
        real,                  parameter           :: OFF_GRID = 0.1
        class(ptcl_extractor), allocatable         :: extractor, mic_extractor
        class(parameters),     allocatable, target :: params
        class(motion_model),   allocatable         :: model
        type(image),           allocatable         :: actual(:), expected(:)
        integer,               allocatable         :: pinds(:)
        real,                  allocatable         :: vals(:,:,:), a(:,:,:), b(:,:,:)
        type(planted_movie) :: movie
        type(image)         :: frame
        type(ori)           :: omic
        type(string)        :: movie_file, model_file, star_file
        real(dp)            :: place(2,NPTCLS), ratio(2), d(2), cx, cy
        real                :: vmin, vmax, vmean, vsdev, corr, centre(2), part(2), aniso(2), err
        integer             :: coords(2,NPTCLS), ldim(2), padded(2), work(2), out(2), mic(2), nframes, iframe, i
        !$ integer :: saved_omp
        write(*,'(A)') 'test_round_trip_native'
        !$ saved_omp = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        allocate(extractor, mic_extractor, params, model, actual(NPTCLS), expected(NPTCLS))
        call movie%new
        ldim    = movie%get_ldim()
        call movie%get_sizes(padded, work, out, mic)
        nframes = movie%get_nframes()
        movie_file = 'tmp_particle_extractor_native.mrc'
        model_file = 'tmp_particle_extractor_native.mmodel'
        star_file  = 'tmp_particle_extractor_native.star'
        allocate(vals(ldim(1),ldim(2),1))
        call frame%new([ldim(1),ldim(2),1], 1., wthreads=.false.)
        do iframe = 1,nframes
            call movie%frame(iframe, 0._dp, .true., [1._dp,1._dp], vals(:,:,1))
            call frame%set_rmat(vals, .false.)
            call frame%write(movie_file, iframe, del_if_exists=(iframe == 1))
        end do
        call frame%kill
        deallocate(vals)
        params%box                  = BOX_TEST
        params%mov_sampling         = 'native'
        params%pcontrast            = 'white'
        params%tof                  = nframes
        params%flipgain             = 'no'
        params%fraction_dose_target = 0.
        params%total_dose           = 0.
        params%eer_upsampling       = 1
        call planted_model(movie, model, params, movie_file, padded, work, out, mic)
        call model%write(star_file, model_file, .true.)
        call del_file(star_file)
        call omic%new(is_ptcl=.false.)
        call omic%set('mcmodel', model_file)
        ! box corners on the micrograph's grid, counted from zero as a project holds them
        coords(:,1) = [INSET, INSET]
        coords(:,2) = [mic(1) - BOX_TEST - INSET, INSET]
        coords(:,3) = [INSET, mic(2) - BOX_TEST - INSET]
        coords(:,4) = [mic(1) - BOX_TEST - INSET, mic(2) - BOX_TEST - INSET]
        pinds = [(i, i=1,NPTCLS)]
        ratio = real(padded,dp)/real(out,dp)
        call extractor%init_mov(omic, params)
        call assert_true(extractor%from_mov() .and. extractor%l_poly, 'the native particles are extracted from the frames through the patch model')
        call assert_real(1., extractor%get_smpd(), 0., 'at the movie''s own sampling, exactly')
        call assert_int(BOX_NATIVE, extractor%get_box(), 'in the even box nearest the given one over the nominal scale')
        call assert_int(BOX_WINDOW, extractor%box_pd, 'cut from a window that follows the native box')
        call assert_true(all(extractor%ldim_sc(1:2) == padded) .and. all(extractor%frames(1)%get_ldim() == [padded(1),padded(2),1]), &
            &'from frames of the padded size, which are not scaled')
        err = 0.
        do i = 1,NPTCLS
            ! zero-based on both grids: only the place the polynomial takes is counted from one
            place(:,i) = real(coords(:,i) + BOX_TEST/2,dp)*ratio
            call extractor%centre_on_frames(coords(:,i), centre, part, cx, cy)
            call assert_true(all(centre == aint(centre)) .and. all(part >= 0.) .and. all(part < 1.), &
                &'a centre is a whole native pixel for the window and a part of one for the sub-pixel shift')
            call assert_real(0., real(maxval(abs(real(centre,dp) + real(part,dp) - place(:,i)))), EXACT, &
                &'a box''s centre scales from the first sample: the micrograph''s by the padded size over the output size')
            call assert_true(all(min(part, 1. - part) > OFF_GRID), 'and is no whole native pixel in this fixture')
            call assert_real(0., real(max(abs(cx - (place(1,i) + 1._dp)), abs(cy - (place(2,i) + 1._dp)))), 1.e-9, &
                &'the motion is read at that centre plus one, not at the scaled one-based centre')
            do iframe = 1,nframes
                call extractor%evaluate_local_shift(iframe, place(1,i) + 1._dp, place(2,i) + 1._dp, aniso)
                d   = movie%drift(iframe) + movie%local(place(1,i) + 1._dp, place(2,i) + 1._dp, iframe)
                err = max(err, real(maxval(abs(real(extractor%isoshifts(:,iframe) + aniso,dp) - d))))
            end do
        end do
        call assert_real(0., err, EXACT, 'a native particle''s shift in a frame is the planted drift and local motion at its centre, unscaled')
        do i = 1,NPTCLS
            call actual(i)%new([BOX_NATIVE,BOX_NATIVE,1], 1., wthreads=.false.)
            call expected(i)%new([BOX_NATIVE,BOX_NATIVE,1], 1., wthreads=.false.)
        end do
        allocate(vals(BOX_NATIVE,BOX_NATIVE,1))
        ! only the normalisation after the cut is shared with the extractor
        call mic_extractor%init_mic(BOX_NATIVE, .false.)
        call extractor%extract_particles(pinds, coords, actual, vmin, vmax, vmean, vsdev)
        do i = 1,NPTCLS
            ! the native box's first sample: the centre less half the box, as a one-based place of the scene
            call movie%rest_from(1._dp + place(:,i) - real(BOX_NATIVE/2,dp), [1._dp,1._dp], vals(:,:,1))
            call expected(i)%set_rmat(vals, .false.)
            call mic_extractor%post_process(expected(i))
            a    = actual(i)%get_rmat()
            b    = expected(i)%get_rmat()
            a    = a - sum(a)/real(size(a))
            b    = b - sum(b)/real(size(b))
            corr = sum(a*b)/sqrt(sum(a*a)*sum(b*b))
            call assert_true(corr > CORR_PLACED, 'a native particle is the scene at rest about its centre, a native pixel a sample')
            call actual(i)%kill
            call expected(i)%kill
        end do
        call extractor%kill
        call mic_extractor%kill
        call model%kill
        call movie%kill
        call omic%kill
        call del_file(movie_file)
        call del_file(model_file)
        !$ call omp_set_num_threads(saved_omp)
    end subroutine test_round_trip_native

    ! The native box is one even size and no axis sets it: the even size nearest the given box over the nominal
    ! scale, 0.72 here. Of 28 that is 38.9, so 38, where the second axis's own ratio, 240/172, gives 39.07 and 40;
    ! of 208 it is 288.9, so 288, where either axis's ratio gives more than 289 and 290
    subroutine test_native_box()
        use simple_test_motion_fixture, only: planted_movie
        integer,               parameter           :: GIVEN(3) = [24,28,208], NATIVE(3) = [34,38,288]
        class(ptcl_extractor), allocatable         :: extractor
        class(parameters),     allocatable, target :: params
        class(motion_model),   allocatable         :: model
        type(planted_movie) :: movie
        type(string)        :: movie_file, model_file, star_file
        real(dp)            :: per_mic(2)
        integer             :: padded(2), work(2), out(2), mic(2), funit, ios, i
        write(*,'(A)') 'test_native_box'
        allocate(extractor, params, model)
        call movie%new
        call movie%get_sizes(padded, work, out, mic)
        model_file = 'tmp_particle_extractor_box.mmodel'
        star_file  = 'tmp_particle_extractor_box.star'
        movie_file = 'tmp_particle_extractor_box.mrc'
        params%flipgain             = 'no'
        params%fraction_dose_target = 0.
        params%total_dose           = 0.
        params%eer_upsampling       = 1
        ! the model as init_mov loads it, without the movie's frames: a placeholder stands for the movie
        open(newunit=funit, file=movie_file%to_char(), status='replace', action='write', iostat=ios)
        call assert_int(0, ios, 'the movie''s placeholder is written')
        close(funit)
        call planted_model(movie, model, params, movie_file, padded, work, out, mic)
        call model%write(star_file, model_file, .true.)
        call del_file(star_file)
        do i = 1,size(GIVEN)
            extractor%docname = model_file
            extractor%box     = GIVEN(i)
            call extractor%load_model_metadata(params, .true.)
            call assert_int(NATIVE(i), extractor%get_box(), 'the native box is the even size nearest the given one over the nominal scale')
            call assert_int(GIVEN(i), extractor%box_mic, 'the corners stay those of the given box on the micrograph''s grid')
            per_mic = extractor%get_frame_per_mic()
            call assert_true(all(per_mic == real(padded,dp)/real(out,dp)) .and. all(extractor%frame_per_native == 1._dp), &
                &'a micrograph pixel is the padded size over the output size in native ones, an axis at a time')
            call extractor%kill
            extractor%docname = model_file
            extractor%box     = GIVEN(i)
            call extractor%load_model_metadata(params, .false.)
            per_mic = extractor%get_frame_per_mic()
            call assert_true(extractor%get_box() == GIVEN(i) .and. extractor%box_mic == GIVEN(i) .and. all(per_mic == 1._dp), &
                &'without the mode the box and the grid are the micrograph''s')
            call extractor%kill
        end do
        call model%kill
        call movie%kill
        call del_file(movie_file)
        call del_file(model_file)
    end subroutine test_native_box

    ! A model of a correction that padded the frame, worked on a grid of its own and trimmed its output: the two
    ! axes have different ratios at every step. The extractor replays the saved sizes: a shift and a place are
    ! native ones times the output size over the padded size, whatever the micrograph was trimmed to
    subroutine test_saved_sizes_replayed()
        use simple_test_motion_fixture, only: planted_movie
        use simple_test_utils,          only: assert_real
        integer,               parameter           :: BOX_TEST = 24, INSET = 10, NPTCLS = 5
        real,                  parameter           :: EXACT = 1.e-4
        class(ptcl_extractor), allocatable         :: extractor
        class(parameters),     allocatable, target :: params
        class(motion_model),   allocatable         :: model
        type(planted_movie) :: movie
        type(string)        :: movie_file, model_file, star_file
        real(dp)            :: per_axis(2,3)
        integer             :: coords(2,NPTCLS), padded(2), work(2), out(2), mic(2), funit, ios
        write(*,'(A)') 'test_saved_sizes_replayed'
        allocate(extractor, params, model)
        call movie%new
        call movie%get_sizes(padded, work, out, mic)
        per_axis(:,1) = real(padded,dp)/real(out,dp)
        per_axis(:,2) = real(movie%get_ldim(),dp)/real(mic,dp)
        per_axis(:,3) = real(padded,dp)/real(work,dp)
        call assert_true(all(padded > movie%get_ldim()) .and. all(mic < out) .and. all(work > out) .and. &
            &all(abs(per_axis(1,:)/per_axis(2,:) - 1._dp) > 0.003_dp) .and. all(abs(per_axis(:,1)/per_axis(:,2) - 1._dp) > 0.001_dp), &
            &'the model''s sizes pad and trim both axes, and no two of its ratios are the same')
        model_file = 'tmp_particle_extractor_sizes.mmodel'
        star_file  = 'tmp_particle_extractor_sizes.star'
        params%flipgain             = 'no'
        params%fraction_dose_target = 0.
        params%total_dose           = 0.
        params%eer_upsampling       = 1
        ! the model's motion as init_mov loads it, without the movie's frames: a placeholder stands for the movie
        movie_file = 'tmp_particle_extractor_sizes.mrc'
        open(newunit=funit, file=movie_file%to_char(), status='replace', action='write', iostat=ios)
        call assert_int(0, ios, 'the movie''s placeholder is written')
        close(funit)
        call planted_model(movie, model, params, movie_file, padded, work, out, mic)
        call model%write(star_file, model_file, .true.)
        call del_file(star_file)
        extractor%docname = model_file
        extractor%box     = BOX_TEST
        call extractor%load_model_metadata(params, .false.)
        call extractor%prepare_motion(extractor%mmodel%fixed_frame)
        call assert_true(all(extractor%ldim_sc(1:2) == out) .and. extractor%l_poly, 'the frames go to the saved output size')
        coords(:,1) = [INSET, INSET]
        coords(:,2) = [mic(1) - BOX_TEST - INSET, INSET]
        coords(:,3) = [INSET, mic(2) - BOX_TEST - INSET]
        coords(:,4) = [mic(1) - BOX_TEST - INSET, mic(2) - BOX_TEST - INSET]
        coords(:,5) = (mic - BOX_TEST)/2
        call assert_real(0., planted_shift_error(extractor, movie, coords, BOX_TEST, padded, out), EXACT, &
            &'a shift and a place of the micrograph are native ones times the saved output size over the saved padded size')
        call extractor%kill
        call model%kill
        call movie%kill
        call del_file(movie_file)
        call del_file(model_file)
    end subroutine test_saved_sizes_replayed

    ! Frames of 48 x 40 pixels of 1.2 A cropped to 36 x 28 keep three quarters of one axis and seven tenths of the
    ! other. A wave of whole cycles comes back times the frame's dose weight at its frequency on the field's two
    ! sides, 57.6 and 48 A, which the cropped frames' own size and sampling (57.6 and 44.8 A) do not give
    subroutine test_frame_weights_of_the_field()
        use simple_test_utils, only: assert_real
        integer,               parameter   :: NATIVE(2) = [48,40], CROPPED(2) = [36,28], NFR = 4, CYCLES(2) = [5,4]
        real,                  parameter   :: PIXEL_SIZE = 1.2, DOSE = 6.
        class(ptcl_extractor), allocatable :: extractor
        real,                  allocatable :: pixels(:,:,:), found(:,:,:)
        real(dp) :: frequency, critical_dose, dw(NFR), twopi, arg, re, im, err
        integer  :: i, j, iframe
        write(*,'(A)') 'test_frame_weights_of_the_field'
        allocate(extractor, pixels(NATIVE(1),NATIVE(2),1))
        twopi = 2._dp*acos(-1._dp)
        do j = 1,NATIVE(2)
            do i = 1,NATIVE(1)
                pixels(i,j,1) = real(cos(twopi*sum(real(CYCLES*[i-1,j-1],dp)/real(NATIVE,dp)) + 0.4_dp))
            end do
        end do
        extractor%nframes            = NFR
        extractor%ldim               = [NATIVE(1),NATIVE(2),1]
        extractor%ldim_sc            = [CROPPED(1),CROPPED(2),1]
        extractor%l_eer              = .false.
        extractor%total_dose         = real(NFR)*DOSE
        extractor%kv                 = 300.
        extractor%smpd_out           = 1.6
        extractor%mmodel%ldim_padded = NATIVE
        extractor%mmodel%ldim_out    = CROPPED
        extractor%mmodel%smpd_movie  = PIXEL_SIZE
        allocate(extractor%frames(NFR))
        do iframe = 1,NFR
            call extractor%frames(iframe)%new(extractor%ldim, PIXEL_SIZE, wthreads=.false.)
            call extractor%frames(iframe)%set_rmat(pixels, .false.)
        end do
        call extractor%prepare_frames(.true.)
        frequency     = sqrt(sum((real(CYCLES,dp)/(real(NATIVE,dp)*real(PIXEL_SIZE,dp)))**2))
        critical_dose = 0.245_dp*frequency**(-1.665_dp) + 2.81_dp
        do iframe = 1,NFR
            dw(iframe) = exp(-real(iframe-1,dp)*real(DOSE,dp)/(2._dp*critical_dose))
        end do
        dw  = dw/sqrt(sum(dw**2))
        err = 0._dp
        do iframe = 1,NFR
            found = extractor%frames(iframe)%get_rmat()
            re    = 0._dp
            im    = 0._dp
            do j = 1,CROPPED(2)
                do i = 1,CROPPED(1)
                    arg = twopi*sum(real(CYCLES*[i-1,j-1],dp)/real(CROPPED,dp))
                    re  = re + real(found(i,j,1),dp)*cos(arg)
                    im  = im + real(found(i,j,1),dp)*sin(arg)
                end do
            end do
            err = max(err, abs(2._dp*sqrt(re*re + im*im)/real(product(CROPPED),dp) - dw(iframe)))
        end do
        call assert_true(all(shape(found) == [CROPPED(1),CROPPED(2),1]) .and. dw(1) - dw(NFR) > 0.3_dp, &
            &'the frames are cropped, and the dose weights of the wave fall by a third of its amplitude over the frames')
        call assert_real(0., real(err), 1.e-5, 'a frame is weighted at the frequencies of the field''s two sides in Angstrom')
        call extractor%kill
    end subroutine test_frame_weights_of_the_field

    ! A model file that is there and cannot be read, one of version 1, stops the extraction from frames: the
    ! fallback to the micrograph is for a model that is absent
    subroutine test_unreadable_model_stops()
        class(parameters), allocatable, target :: params
        type(convention_extract) :: child
        type(string)             :: model_file
        integer                  :: funit, ios
        write(*,'(A)') 'test_unreadable_model_stops'
        allocate(params)
        params%box       = 8
        params%pcontrast = 'white'
        model_file = 'tmp_particle_extractor_version_1.mmodel'
        open(newunit=funit, file=model_file%to_char(), access='stream', form='unformatted', status='replace', action='write', iostat=ios)
        call assert_int(0, ios, 'the version 1 fixture is written')
        write(funit) 1, 0
        close(funit)
        call child%omic%new(is_ptcl=.false.)
        call child%omic%set('mcmodel', model_file)
        child%params => params
        call child%start(name=string('EXTRACT_MODEL_VERSION_1'))
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'extraction from frames stops on a model file of version 1')
        call child%destroy
        call child%omic%kill
        call del_file(model_file)
    end subroutine test_unreadable_model_stops

    subroutine assert_dose_weighting_report( extractor, applied, model_dw )
        class(ptcl_extractor), intent(in) :: extractor
        logical,               intent(in) :: applied
        logical, optional,     intent(in) :: model_dw
        integer            :: saved_log, scratch_log, ios, nmodel, napplied
        character(len=256) :: line
        character(len=32)  :: label
        logical            :: value
        saved_log = logfhandle
        open(newunit=scratch_log, status='scratch', action='readwrite')
        logfhandle = scratch_log
        call extractor%display()
        logfhandle = saved_log
        rewind(scratch_log)
        nmodel = 0
        napplied = 0
        do
            read(scratch_log,'(A)',iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line, 'doseweighting_') == 0 ) cycle
            read(line,*,iostat=ios) label, value
            call assert_int(0, ios, 'dose-weighting diagnostics contain a logical value')
            if( ios /= 0 ) cycle
            select case(trim(label))
                case('doseweighting_applied')
                    napplied = napplied + 1
                    call assert_true(value .eqv. applied, 'display reports the weighting applied by the constructor')
                case('doseweighting_model')
                    nmodel = nmodel + 1
                    if( present(model_dw) )then
                        call assert_true(value .eqv. model_dw, 'display preserves the saved model weighting flag')
                    endif
            end select
        enddo
        close(scratch_log)
        call assert_int(1, napplied, 'display reports applied dose weighting exactly once')
        call assert_int(merge(1,0,present(model_dw)), nmodel, 'display reports model weighting only for an active model')
    end subroutine assert_dose_weighting_report

    subroutine assert_micrograph_state( extractor, box, neg )
        class(ptcl_extractor), intent(in) :: extractor
        integer,               intent(in) :: box
        logical,               intent(in) :: neg
        logical, allocatable :: mask(:,:,:)
        call assert_dose_weighting_report(extractor, .false.)
        call assert_true(extractor%does_exist(), 'micrograph initialization leaves an active extractor')
        call assert_false(extractor%from_mov(), 'micrograph initialization selects micrograph extraction')
        call assert_false(extractor%from_model(), 'micrograph initialization leaves no active motion model')
        call assert_int(0, extractor%get_nframes(), 'micrograph initialization retains no movie frames')
        call assert_false(extractor%has_frames(), 'micrograph initialization releases movie frames')
        call assert_false(extractor%has_isoshifts(), 'micrograph initialization releases movie shifts')
        call assert_false(extractor%has_weights(), 'micrograph initialization releases frame weights')
        call assert_false(extractor%has_hotpix_coords(), 'micrograph initialization releases defect coordinates')
        call assert_false(extractor%has_model_frameweights(), 'micrograph initialization releases model frame weights')
        call assert_false(extractor%has_particle_frames([1,1], 1), 'micrograph initialization releases the particle cache')
        call assert_int(box, extractor%get_box(), 'micrograph initialization uses the requested particle box')
        call assert_true(extractor%get_l_neg() .eqv. neg, 'micrograph initialization uses the requested particle contrast')
        call extractor%get_particle_mask(mask)
        call assert_true(allocated(mask), 'micrograph initialization creates the normalization mask')
        if( allocated(mask) )then
            call assert_true(all(shape(mask) == [box,box,1]), 'micrograph normalization mask matches the particle box')
            call assert_true(any(mask), 'micrograph normalization mask contains foreground pixels')
            call assert_true(any(.not.mask), 'micrograph normalization mask leaves background pixels')
        endif
    end subroutine assert_micrograph_state

    ! a micrograph's windows and their stack's statistics on a team of three are those of one thread, bit for bit
    subroutine test_mic_windows_team()
        !$ use omp_lib,        only: omp_get_max_threads, omp_set_num_threads
        use simple_test_utils, only: set_fixed_seed
        integer,               parameter   :: NXY = 200, BOXW = 32, NWIN = 24
        class(ptcl_extractor), allocatable :: extractor
        type(image) :: mic, win1(NWIN), win3(NWIN)
        integer, allocatable :: pinds(:)
        integer :: coords(2,NWIN), i, nthr
        real    :: stats1(4), stats3(4)
        logical :: l_same
        call set_fixed_seed(20261284)
        call mic%new([NXY,NXY,1], 1., wthreads=.false.)
        call mic%gauran(0., 1.)
        do i = 1,NWIN
            coords(:,i) = [mod(i-1,6)*30 + 4, ((i-1)/6)*40 + 4]
            call win1(i)%new([BOXW,BOXW,1], 1., wthreads=.false.)
            call win3(i)%new([BOXW,BOXW,1], 1., wthreads=.false.)
        enddo
        pinds = [(i, i = 1,NWIN)]
        allocate(extractor)
        call extractor%init_mic(BOXW, .true.)
        nthr = 1
        !$ nthr = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        call extractor%extract_particles_from_mic(mic, pinds, coords, win1, stats1(1), stats1(2), stats1(3), stats1(4))
        !$ call omp_set_num_threads(3)
        call extractor%extract_particles_from_mic(mic, pinds, coords, win3, stats3(1), stats3(2), stats3(3), stats3(4))
        !$ call omp_set_num_threads(nthr)
        l_same = all(transfer(stats3, [0]) == transfer(stats1, [0]))
        do i = 1,NWIN
            l_same = l_same .and. all(win3(i)%get_rmat() == win1(i)%get_rmat())
        enddo
        call assert_true(l_same, 'a micrograph''s windows and statistics on a team of three are one thread''s')
        call extractor%kill
        call mic%kill
        do i = 1,NWIN
            call win1(i)%kill
            call win3(i)%kill
        enddo
    end subroutine test_mic_windows_team

end submodule simple_particle_extractor_tester
