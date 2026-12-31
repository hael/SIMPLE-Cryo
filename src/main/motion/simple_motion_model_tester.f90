!@descr: unit tests for geometry, binary persistence and polynomial refitting of simple_motion_model, and the planted movie's motion read back from both of its files
module simple_motion_model_tester
use, intrinsic :: iso_fortran_env, only: int8, int32, int64
use simple_core_module_api
use simple_cmdline,      only: cmdline
use simple_motion_model, only: motion_model
use simple_parameters,   only: parameters
use simple_test_utils
use simple_forked_process, only: forked_process, FORK_STATUS_FAILED
implicit none
private
#include "simple_local_flags.inc"

public :: run_all_motion_model_tests

character(len=2), parameter :: FLIP_MODES(5) = ['no', 'x ', 'y ', 'xy', 'yx']

! a motion correction of a movie with nframesgrp outside a time series, which must stop
type, extends(forked_process) :: grouped_movie
  contains
    procedure :: execute => correct_grouped_movie
end type grouped_movie

! the reading of a model's binary file, which must stop on a file of version 1
type, extends(forked_process) :: model_reading
    type(string) :: fname
  contains
    procedure :: execute => read_model_file
end type model_reading

contains

    subroutine run_all_motion_model_tests()
        write(*,'(A)') '**** running all motion model tests ****'
        call test_flipgain_lifecycle()
        call test_movie_geometry()
        call test_binary_roundtrip_with_optional_arrays()
        call test_binary_roundtrip_with_rejected_patch()
        call test_binary_roundtrip_without_optional_arrays()
        call test_refit_polynomial_known_coefficients()
        call test_round_trip_files()
        call test_version_1_refused()
        call test_nframesgrp_outside_tseries()
    end subroutine run_all_motion_model_tests

    ! A file whose header says version 1 stops its reader; the same reader takes a file of this version
    subroutine test_version_1_refused()
        type(model_reading) :: child
        integer             :: funit, ios, version
        write(*,'(A)') 'test_version_1_refused'
        do version = 1,2
            child%fname = 'tmp_motion_model_version.mmodel'
            if( version == 1 )then
                open(newunit=funit, file=child%fname%to_char(), access='stream', form='unformatted', status='replace', action='write', iostat=ios)
                if( ios /= 0 ) THROW_HARD('cannot create the version 1 fixture')
                write(funit) 1, 0
                call write_reference_string(funit, 'tmp_motion_model_movie.mrc')
                call write_reference_string(funit, '')
                call write_reference_string(funit, 'no')
                close(funit)
            else
                call write_reference_binary(child%fname, .true., .true., 'no')
            endif
            call child%start(name=string('MODEL_VERSION_'//int2str(version)))
            call child%await_final_status()
            if( version == 1 )then
                call assert_int(FORK_STATUS_FAILED, child%status(), 'a motion model file of version 1 stops its reader')
            else
                call assert_true(child%status() /= FORK_STATUS_FAILED, 'and the reader takes a file of this version')
            endif
            call child%destroy
            call del_file(child%fname)
        end do
    end subroutine test_version_1_refused

    subroutine read_model_file( self, cline )
        class(model_reading), intent(inout) :: self
        class(cmdline),       intent(inout) :: cline
        class(motion_model), allocatable         :: model
        class(parameters),   allocatable, target :: params
        allocate(model, params)
        call model%read(self%fname, params)
        call model%kill
    end subroutine read_model_file

    ! nframesgrp groups the frames of a time series: elsewhere the grouped movie would be recorded as the movie
    subroutine test_nframesgrp_outside_tseries()
        type(grouped_movie) :: child
        write(*,'(A)') 'test_nframesgrp_outside_tseries'
        call child%start(name=string('NFRAMESGRP_OUTSIDE_TSERIES'))
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'nframesgrp outside a time series stops')
        call child%destroy
    end subroutine test_nframesgrp_outside_tseries

    subroutine correct_grouped_movie( self, cline )
        use simple_motion_correct_iter, only: motion_correct_iter
        class(grouped_movie), intent(inout) :: self
        class(cmdline),       intent(inout) :: cline
        class(motion_correct_iter), allocatable :: mciter
        class(parameters),          allocatable :: params
        type(ctfparams) :: ctfp
        type(ori)       :: orientation
        integer         :: frame_counter
        allocate(mciter, params)
        params%nframesgrp = 2
        frame_counter     = 0
        call orientation%new(is_ptcl=.false.)
        call mciter%iterate(params, cline, ctfp, orientation, string(''), frame_counter, &
            &string('absent_grouped_movie.mrc'), string(''))
    end subroutine correct_grouped_movie

    subroutine test_flipgain_lifecycle()
        use simple_image, only: image
        character(len=2),    parameter           :: EXPECTED_MODES(5) = ['NO', 'X ', 'Y ', 'XY', 'YX']
        class(motion_model), allocatable         :: model
        class(parameters),   allocatable, target :: params
        class(image),        pointer             :: frames(:)
        type(string) :: movie, gain
        integer      :: imode
        write(*,'(A)') 'test_flipgain_lifecycle'
        allocate(model, params)
        allocate(frames(1))
        call frames(1)%new([6,4,1], 1.5, wthreads=.false.)
        movie = 'tmp_motion_model_flipgain_movie.mrc'
        gain  = 'tmp_motion_model_flipgain_gain.mrc'
        call frames(1)%write(movie, del_if_exists=.true.)
        params%fraction_dose_target = 1.5
        params%total_dose = 1.0
        params%eer_upsampling = 1
        call assert_char('no', model%flipgain, 'motion model gain flipping defaults to no')
        do imode = 1,size(FLIP_MODES)
            params%flipgain = FLIP_MODES(imode)
            call model%new(params, movie, [6,4], 1.5, 1, [6,4], [6,4], [6,4], [6,4], 1.5, 1, 1, 300., 1., 0, gain=gain)
            call assert_char(EXPECTED_MODES(imode), model%flipgain,&
                &'constructor stores the gain flipping mode in uppercase')
            params%flipgain = FLIP_MODES(mod(imode,size(FLIP_MODES))+1)
            call assert_char(EXPECTED_MODES(imode), model%flipgain,&
                &'gain flipping is independent of later parameter changes')
            call model%kill()
            call assert_char('no', model%flipgain, 'killing an active model resets gain flipping')
        enddo
        model%flipgain = 'xy'
        call model%kill()
        call assert_char('no', model%flipgain, 'killing an inactive model also resets gain flipping')
        call frames(1)%kill()
        deallocate(frames)
        call del_file(movie)
    end subroutine test_flipgain_lifecycle

    subroutine test_movie_geometry()
        use simple_motion_correct_utils, only: eer_scale_movie_convention
        use simple_starfile_wrappers,    only: starfile_table_type, starfile_table__new, starfile_table__delete,&
            &starfile_table__read, starfile_table__firstobject, starfile_table__nextobject,&
            &starfile_table__getValue_int, starfile_table__getValue_double, EMDL_IMAGE_SIZE_X, EMDL_IMAGE_SIZE_Y,&
            &EMDL_MICROGRAPH_ORIGINAL_PIXEL_SIZE, EMDL_MICROGRAPH_BINNING, EMDL_MICROGRAPH_SHIFT_X
        integer,             parameter           :: INPUT_DIMS(2)  = [8,4], MODES(4) = [1,2,2,2]
        integer,             parameter           :: MOVIE_X(4)     = [8,16,16,8], MOVIE_Y(4) = [4,8,8,4]
        integer,             parameter           :: OUTPUT_X(4)    = [8,8,4,8], OUTPUT_Y(4) = [4,4,2,4]
        real,                parameter           :: PHYSICAL_SMPD  = 1.5, MOVIE_SMPD(4) = [1.5,0.75,0.75,1.5]
        real,                parameter           :: OUTPUT_SMPD(4) = [1.5,1.5,3.,1.5], BINNING(4) = [1.,2.,4.,1.]
        class(motion_model), allocatable         :: model, reread
        class(parameters),   allocatable, target :: params
        type(starfile_table_type) :: table
        type(string)              :: movie, binfile, starfile
        real(dp)                  :: value
        real                      :: smpd_decoded
        integer                   :: icase, funit, ios, ivalue, iobject, ldim_decoded(2), output(2)
        logical                   :: ok
        write(*,'(A)') 'test_movie_geometry'
        allocate(model, reread, params)
        params%fraction_dose_target = 1.
        params%total_dose = 2.
        binfile  = 'tmp_motion_model_geometry.bin'
        starfile = 'tmp_motion_model_geometry.star'
        call eer_scale_movie_convention(PHYSICAL_SMPD, INPUT_DIMS, 1, smpd_decoded, ldim_decoded)
        call assert_true(all(ldim_decoded == [8,4]), 'EER mode one preserves dimensions')
        call assert_real(1.5, smpd_decoded, 0., 'EER mode one preserves sampling')
        call eer_scale_movie_convention(PHYSICAL_SMPD, INPUT_DIMS, 2, smpd_decoded, ldim_decoded)
        call assert_true(all(ldim_decoded == [16,8]), 'EER mode two doubles both dimensions')
        call assert_real(0.75, smpd_decoded, 0., 'EER mode two halves sampling')
        do icase = 1,size(MODES)
            if( icase < 4 )then
                movie = 'tmp_motion_model_geometry.eer'
            else
                movie = 'tmp_motion_model_geometry.mrc'
            endif
            ! Constructor metadata only: no EER decoder reads this placeholder.
            open(newunit=funit, file=movie%to_char(), status='replace', action='write', iostat=ios)
            if( ios /= 0 ) THROW_HARD('cannot create motion model geometry fixture')
            close(funit)
            params%eer_upsampling = MODES(icase)
            output = [OUTPUT_X(icase),OUTPUT_Y(icase)]
            call model%new(params, movie, INPUT_DIMS, PHYSICAL_SMPD, 2, [MOVIE_X(icase),MOVIE_Y(icase)], output, output, output, &
                &OUTPUT_SMPD(icase), 2, 1, 300., 1., 1)
            call assert_true(model%eer .eqv. (icase < 4), 'only EER movie geometry uses the upsampling mode')
            call assert_true(all(model%ldim_movie == [MOVIE_X(icase),MOVIE_Y(icase)]),&
                &'constructor stores decoded dimensions after exactly one EER conversion')
            call assert_real(MOVIE_SMPD(icase), model%smpd_movie, 0., 'constructor stores decoded movie sampling')
            call assert_true(all(model%ldim_out == output) .and. all(model%ldim_mic == output) .and. all(model%ldim_work == output),&
                &'the output, micrograph and work sizes are those the correction gave')
            call assert_true(all(model%ldim_padded == [MOVIE_X(icase),MOVIE_Y(icase)]), 'and the padded size, on the decoded grid')
            call assert_real(OUTPUT_SMPD(icase), model%smpd, 0., 'the sampling is the micrograph''s nominal one')
            call model%set_drift_offsets([0.,1.], [0.,-0.5])
            call model%write(starfile, binfile, .false.)
            params%eer_upsampling = 1
            call reread%read(binfile, params)
            call assert_true(all(reread%ldim_movie == [MOVIE_X(icase),MOVIE_Y(icase)]),&
                &'binary reading does not upsample saved movie dimensions again')
            call assert_real(MOVIE_SMPD(icase), reread%smpd_movie, 0., 'binary reading preserves decoded sampling')
            call assert_true(all(reread%ldim_padded == [MOVIE_X(icase),MOVIE_Y(icase)]) .and. all(reread%ldim_out == output) .and. &
                &all(reread%ldim_mic == output) .and. all(reread%ldim_work == output), 'binary reading preserves the four sizes')
            call assert_real(OUTPUT_SMPD(icase), reread%smpd, 0., 'binary reading preserves the nominal sampling')
            call assert_int(MODES(icase), reread%eer_upsampling, 'binary reading preserves the saved EER mode')
            call starfile_table__new(table)
            call starfile_table__read(table, starfile, 'general')
            iobject = int(starfile_table__firstobject(table))
            call assert_true(iobject >= 0, 'geometry STAR output contains a general record')
            ok = starfile_table__getValue_int(table, EMDL_IMAGE_SIZE_X, ivalue)
            call assert_true(ok, 'STAR stores the decoded movie width')
            if( ok ) call assert_int(MOVIE_X(icase), ivalue, 'STAR width remains on the decoded grid')
            ok = starfile_table__getValue_int(table, EMDL_IMAGE_SIZE_Y, ivalue)
            call assert_true(ok, 'STAR stores the decoded movie height')
            if( ok ) call assert_int(MOVIE_Y(icase), ivalue, 'STAR height remains on the decoded grid')
            ok = starfile_table__getValue_double(table, EMDL_MICROGRAPH_ORIGINAL_PIXEL_SIZE, value)
            call assert_true(ok, 'STAR stores decoded movie sampling')
            if( ok ) call assert_double(real(MOVIE_SMPD(icase),dp), value, 'STAR sampling matches its decoded dimensions')
            ok = starfile_table__getValue_double(table, EMDL_MICROGRAPH_BINNING, value)
            call assert_true(ok, 'STAR stores a binning')
            if( ok ) call assert_double(real(BINNING(icase),dp), value, 'STAR binning is the nominal sampling over the decoded one')
            call starfile_table__delete(table)
            call starfile_table__new(table)
            call starfile_table__read(table, starfile, 'global_shift')
            iobject = int(starfile_table__firstobject(table))
            iobject = int(starfile_table__nextobject(table))
            call assert_true(iobject >= 0, 'geometry STAR output contains the second frame')
            ok = starfile_table__getValue_double(table, EMDL_MICROGRAPH_SHIFT_X, value)
            call assert_true(ok, 'STAR stores the second frame drift')
            if( ok ) call assert_double(1._dp, value, 'STAR drift is the model''s native drift as it is, whatever the binning')
            call starfile_table__delete(table)
            call model%kill()
            call reread%kill()
            call del_file(movie)
            call del_file(binfile)
            call del_file(starfile)
        enddo
    end subroutine test_movie_geometry

    subroutine test_refit_polynomial_known_coefficients()
        integer, parameter :: NFRAMES_TEST = 7, NGRID = 3, REF_FRAMES(2) = [1,4]
        ! Three samples per spatial axis and six nonzero times give full rank.
        ! Dyadic coordinates/coefficients keep the fixture exact in single precision.
        real(dp), parameter :: GRID(NGRID)    = [-0.5_dp, 0.0_dp, 0.5_dp]
        real(dp), parameter :: COEFF_TOL      = 1.e-10_dp
        real,     parameter :: RMSD_TOL       = 32.0 * epsilon(1.0) ! single-precision evaluation/accumulation
        real(dp), parameter :: RESIDUAL_SCALE = 1.0_dp / 1024.0_dp
        type(motion_model) :: model
        real(dp)           :: coeffs(3,6,2), expected(3,6,2), spatial(6), tau, delta, value(2)
        real(dp)           :: residual(NFRAMES_TEST), expected_rmsd
        real               :: local_x(NFRAMES_TEST,NGRID,NGRID), local_y(NFRAMES_TEST,NGRID,NGRID)
        integer            :: i, j, iframe, itest, ref_frame, term, axis
        character(len=96)  :: message
        write(*,'(A)') 'test_refit_polynomial_known_coefficients'
        ! Every temporal/spatial coefficient is nonzero; X and Y are independent.
        coeffs(:,:,1) = reshape([ &
            & 3, -2,  1,   5,  3, -2,  -4,  2,  3, &
            & 7, -3,  2,  -5,  4, -1,   6, -2, -3], [3,6]) / 1024.0_dp
        coeffs(:,:,2) = reshape([ &
            &-2,  5, -3,   4, -1,  2,   7, -4,  1, &
            &-6,  2,  3,   3, -5,  2,  -1,  4, -2], [3,6]) / 1024.0_dp
        model%nframes = NFRAMES_TEST
        model%ldim_movie = [129,97] ! non-square dimensions catch an X/Y normalization mix-up
        model%nx_patch = NGRID
        model%ny_patch = NGRID
        model%npatch = NGRID*NGRID
        model%fixed_frame = 1
        allocate(model%patch_coords(NGRID,NGRID,2))
        ! This in-memory fixture needs neither movie images nor parameter parsing.
        model%exists = .true.
        do j = 1,NGRID
            do i = 1,NGRID
                model%patch_coords(i,j,:) = real(1.0_dp + (GRID([i,j])+0.5_dp)*real(model%ldim_movie-1,dp))
                spatial = [1.0_dp, GRID(i), GRID(i)**2, GRID(j), GRID(j)**2, GRID(i)*GRID(j)]
                do iframe = 1,NFRAMES_TEST
                    tau = real(iframe-1,dp)
                    ! Independent Horner evaluation of the separable cubic field;
                    ! do not use patch_poly/apply_patch_poly to generate the truth.
                    do axis = 1,2
                        value(axis) = sum(spatial * &
                            &((coeffs(3,:,axis)*tau + coeffs(2,:,axis))*tau + coeffs(1,:,axis))) * tau
                    enddo
                    local_x(iframe,i,j) = real(value(1))
                    local_y(iframe,i,j) = real(value(2))
                enddo
            enddo
        enddo
        call model%set_local_offsets(local_x, local_y)
        do itest = 1,size(REF_FRAMES)
            ref_frame = REF_FRAMES(itest)
            delta = real(ref_frame-1,dp)
            ! For q(t)=a*t+b*t^2+c*t^3, q(t+d)-q(d) has coefficients
            ! [a+2*b*d+3*c*d^2, b+3*c*d, c]. Apply this to each spatial monomial.
            expected(1,:,:) = coeffs(1,:,:) + 2.0_dp*delta*coeffs(2,:,:) + 3.0_dp*delta**2*coeffs(3,:,:)
            expected(2,:,:) = coeffs(2,:,:) + 3.0_dp*delta*coeffs(3,:,:)
            expected(3,:,:) = coeffs(3,:,:)
            call model%refit_polynomial(ref_frame)
            do term = 1,6
                write(message,'(A,I0,A,I0)') 'refit recovers X cubic coefficients, spatial term ',term,', reference ',ref_frame
                call assert_true(all(abs(model%model_coeffs_x(3*term-2:3*term)-expected(:,term,1)) <= COEFF_TOL), message)
                write(message,'(A,I0,A,I0)') 'refit recovers Y cubic coefficients, spatial term ',term,', reference ',ref_frame
                call assert_true(all(abs(model%model_coeffs_y(3*term-2:3*term)-expected(:,term,2)) <= COEFF_TOL), message)
            enddo
            call assert_true(all(abs(model%rmsd_fit) <= RMSD_TOL), 'an exact cubic motion field has zero refit RMSD')
            call assert_true(all(model%local_offsets_x == local_x) .and. all(model%local_offsets_y == local_y), &
                &'refitting preserves the measured local offsets')
            call assert_int(1, model%fixed_frame, 'refitting leaves stored reference-frame metadata unchanged')
        enddo
        ! A residual orthogonal to 1, t, t^2 and t^3 on t=-3,...,3, the quartic of discrete orthogonal polynomials.
        ! It is orthogonal to a constant too, because a patch's shifts are fitted up to an offset of its own.
        do iframe = 1,NFRAMES_TEST
            tau = real(iframe-REF_FRAMES(2),dp)
            residual(iframe) = (7.0_dp*tau**4 - 67.0_dp*tau**2 + 72.0_dp) / 12.0_dp * RESIDUAL_SCALE
            model%local_offsets_x(iframe,:,:) = local_x(iframe,:,:) + real(residual(iframe))
            model%local_offsets_y(iframe,:,:) = local_y(iframe,:,:) - real(2.0_dp*residual(iframe))
        enddo
        call model%refit_polynomial(REF_FRAMES(2))
        call assert_true(all(abs(model%model_coeffs_x-reshape(expected(:,:,1),[18])) <= COEFF_TOL), &
            &'orthogonal residuals leave the fitted X coefficients unchanged')
        call assert_true(all(abs(model%model_coeffs_y-reshape(expected(:,:,2),[18])) <= COEFF_TOL), &
            &'orthogonal residuals leave the fitted Y coefficients unchanged')
        ! its values are 3, -7, 1, 6, 1, -7, 3
        expected_rmsd = sqrt(22.0_dp) * RESIDUAL_SCALE
        call assert_real(real(expected_rmsd), model%rmsd_fit(1), RMSD_TOL, 'X fit RMSD matches the known residual')
        call assert_real(real(2.0_dp*expected_rmsd), model%rmsd_fit(2), RMSD_TOL, 'Y fit RMSD matches the known residual')
        call model%kill()
    end subroutine test_refit_polynomial_known_coefficients

    ! The planted movie's motion in native pixels, as its correction hands it over, read back from both files:
    ! from the binary file as it is, with centres and bounds that are no whole pixels; from the STAR file the
    ! drift from the first frame and the polynomial over the native field, with a binning applied to no number
    subroutine test_round_trip_files()
        use simple_motion_correct_utils, only: apply_patch_poly, pix2polycoords
        use simple_test_motion_fixture,  only: planted_movie
        use simple_starfile_wrappers,    only: starfile_table_type, starfile_table__new, starfile_table__delete,&
            &starfile_table__read, starfile_table__firstobject, starfile_table__nextobject, starfile_table__getValue_double,&
            &EMDL_MICROGRAPH_SHIFT_X, EMDL_MICROGRAPH_SHIFT_Y, EMDL_MICROGRAPH_MOTION_COEFF, EMDL_MICROGRAPH_BINNING
        integer, parameter :: NPATCH(2) = [3,3]
        ! a native pixel, for what goes through single precision and a fit in double
        real, parameter :: EXACT = 1.e-4, RMSD(2) = [0.03125, 0.0703125]
        ! The STAR file's text holds six decimals of a coefficient: half a unit of the last in each of the
        ! 18, times a monomial of at most 1, 1/2 or 1/4 and a power of seven frames up to the cube
        real,                parameter           :: STAR_TEXT = 5.e-7 * 2.75 * 399.
        class(motion_model), allocatable         :: model, reread
        class(parameters),   allocatable, target :: params
        real,                allocatable         :: drift(:,:), local_x(:,:,:), local_y(:,:,:), coords(:,:,:), bounds(:,:,:,:)
        type(planted_movie)       :: movie
        type(starfile_table_type) :: table
        type(string)              :: movie_file, binfile, starfile
        real(dp)                  :: extent(2), place(2), d(2), first(2), found(2), star_drift(2), star_coeffs(36), binning, t
        real                      :: err(2), nominal
        integer                   :: ldim(2), padded(2), work(2), out(2), mic(2), nframes, fixed, iframe, i, j, funit, ios, iobject
        logical                   :: ok, ok_too
        write(*,'(A)') 'test_round_trip_files'
        allocate(model, reread, params)
        call movie%new
        ldim    = movie%get_ldim()
        ! four sizes that all differ, so that none can stand for another
        call movie%get_sizes(padded, work, out, mic)
        nframes = movie%get_nframes()
        fixed   = movie%get_fixed_frame()
        extent  = real(ldim-1,dp)
        nominal = 1./movie%get_scale()
        params%fraction_dose_target = 0.
        params%total_dose           = 0.
        params%eer_upsampling       = 1
        movie_file = 'tmp_motion_model_round_trip.mrc'
        binfile    = 'tmp_motion_model_round_trip.mmodel'
        starfile   = 'tmp_motion_model_round_trip.star'
        ! Constructor metadata only: nothing reads this placeholder.
        open(newunit=funit, file=movie_file%to_char(), status='replace', action='write', iostat=ios)
        if( ios /= 0 ) THROW_HARD('cannot create the round-trip movie placeholder')
        close(funit)
        call model%new(params, movie_file, ldim, 1., nframes, padded, work, out, mic, nominal, nframes, fixed, 300., 0., 0)
        call model%add_patches(NPATCH(1), NPATCH(2))
        allocate(drift(nframes,2), local_x(nframes,NPATCH(1),NPATCH(2)), local_y(nframes,NPATCH(1),NPATCH(2)), &
            &coords(NPATCH(1),NPATCH(2),2), bounds(NPATCH(1),NPATCH(2),2,2))
        do j = 1,NPATCH(2)
            do i = 1,NPATCH(1)
                ! centres at a sixth, a half and five sixths of the field: no whole pixels
                coords(i,j,:)   = real(1._dp + real(2*[i,j]-1,dp)/6._dp*extent)
                bounds(i,j,:,1) = coords(i,j,:) - 60.25
                bounds(i,j,:,2) = coords(i,j,:) + 60.25
            end do
        end do
        do iframe = 1,nframes
            drift(iframe,:) = real(movie%drift(iframe))
            do j = 1,NPATCH(2)
                do i = 1,NPATCH(1)
                    ! a patch's offsets are those of its centre, from the first frame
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
        call model%set_fit_rmsd(RMSD)
        call model%write(starfile, binfile, .true.)
        call reread%read(binfile, params)
        call assert_int(fixed, reread%fixed_frame, 'the binary file keeps the fixed frame')
        call assert_true(reread%patch_accepted .and. all(reread%ldim_movie == ldim) .and. all(reread%ldim_padded == padded) .and. &
            &all(reread%ldim_out == out) .and. all(reread%ldim_mic == mic) .and. all(reread%ldim_work == work), &
            &'and the acceptance of the patch model and each of the five sizes, none of which is another''s')
        call assert_real(nominal, reread%smpd, 0., 'and the micrograph''s nominal sampling')
        call assert_true(all(reread%patch_coords == coords) .and. all(reread%patch_bounds == bounds) .and. any(coords /= anint(coords)), &
            &'and the patches'' centres and bounds as the positions they are, no whole pixels')
        call assert_true(all(reread%rmsd_fit == RMSD), 'and the fit''s residual of each axis')
        call assert_true(all(reread%drift_offsets_x == drift(:,1)) .and. all(reread%drift_offsets_y == drift(:,2)) .and. &
            &all(reread%local_offsets_x == local_x) .and. all(reread%local_offsets_y == local_y), &
            &'and the drift and the local offsets in native pixels, the bits it was given')
        ! the STAR file's tables
        call starfile_table__new(table)
        call starfile_table__read(table, starfile, 'general')
        iobject = int(starfile_table__firstobject(table))
        ok      = starfile_table__getValue_double(table, EMDL_MICROGRAPH_BINNING, binning)
        call assert_true(ok .and. iobject >= 0, 'the STAR file holds a binning')
        call assert_real(nominal, real(binning), 1.e-5, 'which is the nominal sampling over the native one')
        call starfile_table__delete(table)
        call starfile_table__new(table)
        call starfile_table__read(table, starfile, 'local_motion_model')
        iobject = int(starfile_table__firstobject(table))
        do i = 1,36
            ok = starfile_table__getValue_double(table, EMDL_MICROGRAPH_MOTION_COEFF, star_coeffs(i))
            call assert_true(ok .and. iobject >= 0, 'the STAR file holds 36 coefficients of local motion')
            iobject = int(starfile_table__nextobject(table))
        end do
        call starfile_table__delete(table)
        call starfile_table__new(table)
        call starfile_table__read(table, starfile, 'global_shift')
        iobject = int(starfile_table__firstobject(table))
        call reread%refit_polynomial(fixed)
        err = 0.
        do iframe = 1,nframes
            ok     = starfile_table__getValue_double(table, EMDL_MICROGRAPH_SHIFT_X, star_drift(1))
            ok_too = starfile_table__getValue_double(table, EMDL_MICROGRAPH_SHIFT_Y, star_drift(2))
            call assert_true(ok .and. ok_too .and. iobject >= 0, 'the STAR file holds a drift for every frame')
            iobject = int(starfile_table__nextobject(table))
            d = movie%drift(iframe) - movie%drift(1)
            call assert_real(0., real(maxval(abs(star_drift - d))), EXACT, 'the STAR file holds the planted native drift from the first frame, on both axes')
            do j = 1,4
                do i = 1,5
                    place = 1._dp + real([(i-1)*(ldim(1)-1)/4, (j-1)*(ldim(2)-1)/3],dp)
                    d     = movie%local(place(1), place(2), iframe)
                    first = movie%local(place(1), place(2), 1)
                    t     = real(iframe - fixed,dp)
                    found(1) = real(apply_patch_poly(reread%model_coeffs_x, pix2polycoords(place(1), extent(1)), pix2polycoords(place(2), extent(2)), t),dp)
                    found(2) = real(apply_patch_poly(reread%model_coeffs_y, pix2polycoords(place(1), extent(1)), pix2polycoords(place(2), extent(2)), t),dp)
                    err(1)   = max(err(1), real(maxval(abs(found - d))))
                    t        = real(iframe - 1,dp)
                    found(1) = real(apply_patch_poly(star_coeffs(1:18), pix2polycoords(place(1), extent(1)), pix2polycoords(place(2), extent(2)), t),dp)
                    found(2) = real(apply_patch_poly(star_coeffs(19:36), pix2polycoords(place(1), extent(1)), pix2polycoords(place(2), extent(2)), t),dp)
                    err(2)   = max(err(2), real(maxval(abs(found - (d - first)))))
                end do
            end do
        end do
        call starfile_table__delete(table)
        call assert_real(0., err(1), EXACT, 'the binary file''s offsets refit over the native field to the planted local motion from the fixed frame')
        call assert_real(0., err(2), EXACT + STAR_TEXT, 'the STAR file''s polynomial over the native field is the planted local motion from the first frame')
        call model%kill
        call reread%kill
        call movie%kill
        call del_file(movie_file)
        call del_file(binfile)
        call del_file(starfile)
    end subroutine test_round_trip_files

    subroutine test_binary_roundtrip_with_optional_arrays()
        write(*,'(A)') 'test_binary_roundtrip_with_optional_arrays'
        call test_binary_roundtrip(&
            &string('tmp_motion_model_patched_input.bin'),&
            &string('tmp_motion_model_patched_output.bin'),&
            &string('tmp_motion_model_patched_output.star'), .true., .true.)
    end subroutine test_binary_roundtrip_with_optional_arrays

    subroutine test_binary_roundtrip_with_rejected_patch()
        write(*,'(A)') 'test_binary_roundtrip_with_rejected_patch'
        call test_binary_roundtrip(&
            &string('tmp_motion_model_rejected_patch_input.bin'),&
            &string('tmp_motion_model_rejected_patch_output.bin'),&
            &string('tmp_motion_model_rejected_patch_output.star'), .true., .false.)
    end subroutine test_binary_roundtrip_with_rejected_patch

    subroutine test_binary_roundtrip_without_optional_arrays()
        write(*,'(A)') 'test_binary_roundtrip_without_optional_arrays'
        call test_binary_roundtrip(&
            &string('tmp_motion_model_minimal_input.bin'),&
            &string('tmp_motion_model_minimal_output.bin'),&
            &string('tmp_motion_model_minimal_output.star'), .false., .false.)
    end subroutine test_binary_roundtrip_without_optional_arrays

    subroutine test_binary_roundtrip( input_bin, output_bin, output_star, with_optional_arrays, patch_accepted )
        type(string), intent(in) :: input_bin, output_bin, output_star
        logical,      intent(in) :: with_optional_arrays, patch_accepted
        class(motion_model), allocatable         :: model
        class(parameters),   allocatable, target :: params
        class(cmdline),      allocatable         :: cline
        integer :: imode
        allocate(model, params, cline)
        ! a program outside every UI table: parameters is only the container
        ! here, and a registered program (motion_correct requires a project)
        ! made the result depend on whether an earlier suite built the UI
        ! (the SIMPLE_UNIT_ORDER=reverse run of test=units failed)
        call cline%set('prg', 'motion_model_tester')
        call cline%set('mkdir', 'no')
        call cline%set('smpd', 1.5)
        call cline%set('kv', 300.)
        call cline%set('total_dose', 40.)
        call cline%set('fraction_dose_target', 1.5)
        ! a runtime movie scale (smpd/smpd_downscale) other than the file's: read must use stored metadata
        call cline%set('smpd_downscale', 3.0)
        call params%new(cline)
        call assert_real(0.5, params%scale_movies, 1.e-6, 'the parameters scale movies by 0.5, unlike the file')
        call del_file(input_bin)
        call del_file(output_bin)
        call del_file(output_star)
        do imode = 1,size(FLIP_MODES)
            ! Deliberately disagree with the file: read must use stored metadata.
            params%flipgain = FLIP_MODES(mod(imode,size(FLIP_MODES))+1)
            call write_reference_binary(input_bin, with_optional_arrays, patch_accepted, FLIP_MODES(imode))
            call model%read(input_bin, params)
            call assert_char(FLIP_MODES(imode), model%flipgain, 'binary gain flipping overrides runtime parameters')
            call assert_true(model%patch_accepted .eqv. patch_accepted,&
                &'motion model read preserves patch acceptance')
            call model%write(output_star, output_bin, patch_accepted)
            call assert_true(file_exists(output_bin), 'motion model roundtrip writes a binary model')
            call assert_true(binary_files_equal(input_bin, output_bin),&
                &'motion model read/write preserves the independently generated binary payload')
        enddo
        call model%kill()
        call del_file(input_bin)
        call del_file(output_bin)
        call del_file(output_star)
        call cline%kill()
    end subroutine test_binary_roundtrip

    subroutine write_reference_binary( fname, with_optional_arrays, patch_accepted, flipgain )
        type(string),     intent(in) :: fname
        logical,          intent(in) :: with_optional_arrays, patch_accepted
        character(len=*), intent(in) :: flipgain
        integer,          allocatable :: outlier_coords(:,:)
        real,             allocatable :: drift_x(:), drift_y(:), frameweights(:)
        real,             allocatable :: patch_bounds(:,:,:,:), patch_coords(:,:,:), local_x(:,:,:), local_y(:,:,:)
        character(len=:), allocatable :: gain
        integer(int8) :: flag
        integer       :: funit, ios, i, noutliers
        integer       :: file_version, model_version
        integer       :: ldim_movie(2), ldim_padded(2), ldim_out(2), ldim_mic(2), ldim_work(2)
        integer       :: nframes, total_nframes, npatch, nx_patch, ny_patch
        integer       :: fixed_frame, eer_fraction, eer_upsampling
        real          :: smpd_movie, smpd
        real          :: voltage, dose_per_frame, target_dose_per_frame
        real          :: total_dose, accumulated_dose, rmsd_fit(2)
        real(dp)      :: coeffs_x(18), coeffs_y(18)
        file_version         = 2
        model_version        = 0
        smpd_movie           = 1.5
        ldim_movie           = [9, 7]
        ldim_padded          = [10, 8]
        ldim_out             = [8, 6]
        ldim_mic             = [6, 6]
        ldim_work            = [8, 8]
        smpd                 = 1.75
        nframes              = 3
        total_nframes        = 4
        voltage              = 300.0
        dose_per_frame       = 1.0
        target_dose_per_frame = 2.5
        total_dose           = 10.0
        accumulated_dose     = 3.0
        rmsd_fit             = [0.125, 0.25]
        fixed_frame          = 2
        eer_fraction         = 0
        eer_upsampling       = 1
        allocate(drift_x(nframes), drift_y(nframes), frameweights(nframes))
        drift_x              = [0.0, 0.25, -0.5]
        drift_y              = [0.0, -0.75, 0.125]
        frameweights         = [0.2, 0.3, 0.5]
        coeffs_x             = [(real(i,dp) / 100.0_dp, i=1,18)]
        coeffs_y             = -coeffs_x
        if( with_optional_arrays )then
            gain       = 'tmp_motion_model_gain.mrc'
            nx_patch   = 3
            ny_patch   = 2
            npatch     = nx_patch * ny_patch
            noutliers  = 2
            allocate(patch_bounds(nx_patch,ny_patch,2,2))
            allocate(patch_coords(nx_patch,ny_patch,2))
            allocate(local_x(nframes,nx_patch,ny_patch), local_y(nframes,nx_patch,ny_patch))
            allocate(outlier_coords(2,noutliers))
            patch_bounds  = reshape([(real(i) / 4.0, i=1,size(patch_bounds))], shape(patch_bounds))
            patch_coords  = reshape([(real(i) / 10.0, i=1,size(patch_coords))], shape(patch_coords))
            local_x       = reshape([(real(i) / 20.0, i=1,size(local_x))], shape(local_x))
            local_y       = -local_x
            outlier_coords = reshape([1, 2, 7, 8], shape(outlier_coords))
        else
            gain       = ''
            nx_patch   = 0
            ny_patch   = 0
            npatch     = 0
            noutliers  = 0
        endif
        open(newunit=funit, file=fname%to_char(), access='stream', form='unformatted',&
            &status='replace', action='write', iostat=ios)
        if( ios /= 0 ) THROW_HARD('cannot create motion model test fixture')
        write(funit) file_version, model_version
        call write_reference_string(funit, 'tmp_motion_model_movie.mrc')
        call write_reference_string(funit, gain)
        call write_reference_string(funit, trim(flipgain))
        write(funit) smpd_movie, ldim_movie, ldim_padded, ldim_out, ldim_mic, ldim_work, smpd
        write(funit) nframes, total_nframes
        write(funit) voltage, dose_per_frame, target_dose_per_frame, total_dose, accumulated_dose
        write(funit) rmsd_fit, fixed_frame
        flag = 1_int8
        write(funit) flag
        flag = 0_int8
        write(funit) flag
        flag = merge(1_int8, 0_int8, patch_accepted)
        write(funit) flag
        write(funit) eer_fraction, eer_upsampling
        write(funit) drift_x, drift_y
        write(funit) frameweights
        write(funit) npatch, nx_patch, ny_patch
        if( with_optional_arrays )then
            write(funit) patch_bounds, patch_coords
            write(funit) coeffs_x, coeffs_y
            write(funit) local_x, local_y
        endif
        write(funit) noutliers
        if( with_optional_arrays ) write(funit) outlier_coords
        close(funit)
        deallocate(drift_x, drift_y, frameweights)
        if( allocated(patch_bounds) ) deallocate(patch_bounds)
        if( allocated(patch_coords) ) deallocate(patch_coords)
        if( allocated(local_x) ) deallocate(local_x)
        if( allocated(local_y) ) deallocate(local_y)
        if( allocated(outlier_coords) ) deallocate(outlier_coords)
    end subroutine write_reference_binary

    subroutine write_reference_string( funit, text )
        integer,          intent(in) :: funit
        character(len=*), intent(in) :: text
        integer(int32) :: n
        n = len(text)
        write(funit) n
        if( n > 0 ) write(funit) text
    end subroutine write_reference_string

    logical function binary_files_equal( fname1, fname2 )
        type(string), intent(in) :: fname1, fname2
        integer(int8), allocatable :: bytes1(:), bytes2(:)
        integer(int64) :: nbytes1, nbytes2
        integer        :: unit1, unit2, ios
        binary_files_equal = .false.
        inquire(file=fname1%to_char(), size=nbytes1, iostat=ios)
        if( ios /= 0 ) return
        inquire(file=fname2%to_char(), size=nbytes2, iostat=ios)
        if( ios /= 0 .or. nbytes1 /= nbytes2 ) return
        allocate(bytes1(nbytes1), bytes2(nbytes2))
        open(newunit=unit1, file=fname1%to_char(), access='stream', form='unformatted',&
            &status='old', action='read', iostat=ios)
        if( ios /= 0 ) return
        open(newunit=unit2, file=fname2%to_char(), access='stream', form='unformatted',&
            &status='old', action='read', iostat=ios)
        if( ios /= 0 )then
            close(unit1)
            return
        endif
        read(unit1) bytes1
        read(unit2) bytes2
        close(unit1)
        close(unit2)
        binary_files_equal = all(bytes1 == bytes2)
        deallocate(bytes1, bytes2)
    end function binary_files_equal

end module simple_motion_model_tester
