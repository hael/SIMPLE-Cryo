!@descr: unit tests for one movie as a stack (simple_movie_stack): the reduction, the repair's draws, the sampling the whole frames are aligned at, and the two sums against closed forms
! Small movies are written, read and corrected as production does it. A scaled frame's spectrum is held against
! the Fourier components of the native pixels; the repair and the alignment against their serial bits; the sums
! against constant frames, and against frames of a few cosines seen through a field that grows with time.
submodule (simple_movie_stack) simple_movie_stack_tester
!$ use omp_lib,                    only: omp_get_max_threads, omp_set_num_threads
use simple_fileio,                 only: del_file
use simple_type_defs,              only: CORRW_CRIT
use simple_test_motion_fixture,    only: motion_scene, planted_field, dft_component, spectra_of
use simple_test_utils,             only: assert_true, assert_int, set_fixed_seed
use, intrinsic :: iso_c_binding,   only: c_loc, c_intptr_t
use, intrinsic :: iso_fortran_env, only: int8
implicit none

real(dp), parameter :: PI_DP = 3.14159265358979323846264338327950_dp

contains

    module subroutine run_all_movie_stack_tests()
        write(*,'(A)') '**** running all movie stack tests ****'
        call test_reduction()
        call test_repair_draws()
        call test_drift_removed()
        call test_whole_frame_sampling()
        call test_any_team()
        call test_constant_frames()
        call test_field_control()
    end subroutine run_all_movie_stack_tests

    ! the parameters a small movie is corrected with
    subroutine fixture_params( params, scale )
        class(parameters), intent(inout) :: params
        real,              intent(in)    :: scale
        params%scale_movies   = scale
        params%hp             = 60.
        params%lpstart        = 8.
        params%lpstop         = 5.
        params%trs            = 8.
        params%wcrit_enum     = CORRW_CRIT
        params%eer_upsampling = 1
        params%mcconvention   = 'simple'
    end subroutine fixture_params

    subroutine write_movie( fname, vals )
        class(string), intent(in) :: fname
        real,          intent(in) :: vals(:,:,:)
        type(image) :: frame
        integer     :: iframe
        call frame%new([size(vals,1),size(vals,2),1], 1., wthreads=.false.)
        do iframe = 1,size(vals,3)
            call frame%set_rmat(vals(:,:,iframe:iframe), .false.)
            call frame%write(fname, iframe, del_if_exists=(iframe == 1))
        end do
        call frame%kill
    end subroutine write_movie

    ! A scaled frame's half spectrum is the native frame's Fourier components with the origin at the centre pixel,
    ! cut to the scaled grid; its sampling is the native one times the ratio of the sizes, which is not the scale
    ! asked for where the scaled size was rounded. Batches of seven, of three (the last one a single frame) and of
    ! one frame give the same bytes, the second and the third under forced teams
    subroutine test_reduction()
        integer,            parameter           :: NX = 130, NY = 96, NF = 7, SCALED(2) = [98,72], PER_BATCH(3) = [7,3,1], STRIDE = 53
        real,               parameter           :: SCALE = 0.75, REL_TOL = 2.e-5
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        complex,            allocatable         :: whole(:,:,:)
        real,               allocatable         :: sum_whole(:,:,:), sum_found(:,:,:), rmat(:,:,:)
        type(image)    :: frame, mic
        type(string)   :: movie
        complex(dp)    :: oracle
        real(dp)       :: err, top
        real           :: vals(NX,NY,NF)
        integer(int64) :: bytes_frame
        integer        :: iframe, icase, h, k, kphys, n, nthr_saved
        write(*,'(A)') 'test_reduction'
        nthr_saved = omp_get_max_threads()
        allocate(params, stack)
        call fixture_params(params, SCALE)
        call set_fixed_seed(20261231)
        call frame%new([NX,NY,1], 1., wthreads=.false.)
        do iframe = 1,NF
            call frame%gauran(0., 1.)
            rmat = frame%get_rmat()
            vals(:,:,iframe) = rmat(:NX,:NY,1)
        end do
        call frame%kill
        movie = 'tmp_movie_stack_reduction.mrc'
        call write_movie(movie, vals)
        do icase = 1,size(PER_BATCH)
            ! the bound that lets a batch hold this many frames: the bytes of one, and half as much
            bytes_frame       = 4_int64*NX*NY + 8_int64*(NX/2+1)*NY + 8_int64*(SCALED(1)/2+1)*SCALED(2)
            stack%batch_bytes = PER_BATCH(icase)*bytes_frame + bytes_frame/2
            !$ call omp_set_num_threads(icase)
            call stack%new(params, movie, 1., 300.)
            call stack%plain_sum(mic)
            call assert_int(PER_BATCH(icase), stack%nframes_batch, 'the byte bound sets the native frames of a batch')
            call assert_int(NF, stack%ntransforms(NATIVE), 'a native frame is transformed once')
            if( icase == 1 )then
                whole     = stack%spectra
                sum_whole = mic%get_rmat()
                call assert_true(all(shape(whole) == [SCALED(1)/2+1,SCALED(2),NF]), 'the spectra are those of the scaled grid')
                call assert_true(abs(stack%smpd_frames - real(NX)/real(SCALED(1))) < 1.e-6 .and. abs(stack%get_smpd() - 1./SCALE) < 1.e-6, &
                    &'a scaled frame is sampled at the native sampling times the ratio of the sizes')
                err = 0._dp
                top = 0._dp
                n   = 0
                do iframe = 1,NF,3
                    do kphys = 1,size(whole,2)
                        k = kphys - 1 - merge(size(whole,2), 0, kphys - 1 >= size(whole,2)/2)
                        do h = 0,size(whole,1)-1
                            n = n + 1
                            if( mod(n,STRIDE) /= 0 ) cycle
                            oracle = dft_component(vals(:,:,iframe), NX/2+1, NY/2+1, h, k)
                            err    = max(err, abs(cmplx(whole(h+1,kphys,iframe),kind=dp) - oracle))
                            top    = max(top, abs(oracle))
                        end do
                    end do
                end do
                call assert_true(top > 0._dp .and. err <= REL_TOL*top, &
                    &'a scaled frame''s spectrum is the native frame''s Fourier components, the origin at the centre pixel')
            else
                sum_found = mic%get_rmat()
                call assert_true(all(stack%spectra == whole) .and. all(sum_found == sum_whole), &
                    &'a movie reduced in several batches of frames, by any team, has the bytes of the movie reduced in one')
            endif
        end do
        !$ call omp_set_num_threads(nthr_saved)
        stack%batch_bytes = MOTION_BATCH_BYTES
        call stack%kill
        call mic%kill
        call del_file(movie)
    end subroutine test_reduction

    ! A movie with hot pixels in a corner, on an edge, alone and as a block (the repair's median and both of its
    ! drawn branches) is repaired and aligned as a whole. Its frames and its shifts are the serial bits for any
    ! team; the draws follow from the movie's file name, not from its folder or from the movies before it
    subroutine test_repair_draws()
        integer, parameter :: NX = 128, NY = 96, NF = 6
        ! the planted pixels: a corner, an edge, an isolated one, and a block whose centre has no sound neighbour
        integer,           parameter           :: CORNER(2) = [1,1], EDGE(2) = [3,50], ALONE(2) = [100,20], BLOCK_FROM(2) = [60,40], BLOCK_SIDE = 13
        real,              parameter           :: PLANTED = 1000., SAME = 1.e-3
        class(parameters), allocatable, target :: params
        type(image)  :: frame, scene
        type(string) :: movie_a, movie_b
        complex      :: serial(NX/2+1,NY,NF), found(NX/2+1,NY,NF)
        real         :: vals(NX,NY,NF), other(NX,NY,NF), shifts_serial(NF,2), shifts(NF,2)
        logical      :: hot(NX,NY), drawn(NX,NY)
        integer      :: iframe, i, j, team, nfound, nthr_saved, ncalls, irep
        integer(int8), allocatable :: pad(:)
        logical :: l_diag_direct
        write(*,'(A)') 'test_repair_draws'
        ncalls = 0
        l_diag_direct = .false.
        call diag_processor
        hot = .false.
        hot(CORNER(1),CORNER(2)) = .true.
        hot(EDGE(1),EDGE(2))     = .true.
        hot(ALONE(1),ALONE(2))   = .true.
        hot(BLOCK_FROM(1):BLOCK_FROM(1)+BLOCK_SIDE-1,BLOCK_FROM(2):BLOCK_FROM(2)+BLOCK_SIDE-1) = .true.
        drawn = hot
        drawn(ALONE(1),ALONE(2)) = .false.
        ! two movies of one geometry and the same pixels: only their names differ
        movie_a = 'tmp_movie_stack_repair_a.mrc'
        movie_b = 'tmp_movie_stack_repair_b.mrc'
        call set_fixed_seed(20261230)
        call frame%new([NX,NY,1], 1., wthreads=.false.)
        call scene%new([NX,NY,1], 1., wthreads=.false.)
        call scene%gauran(0., 1.)
        do iframe = 1,NF
            ! the frames share a scene, so that there is something to align
            call frame%gauran(0., 0.5)
            call frame%add(scene)
            do j = 1,NY
                do i = 1,NX
                    if( hot(i,j) ) call frame%set([i,j,1], PLANTED)
                enddo
            enddo
            call frame%write(movie_a, iframe, del_if_exists=(iframe == 1))
            call frame%write(movie_b, iframe, del_if_exists=(iframe == 1))
        enddo
        call frame%kill
        call scene%kill
        allocate(params)
        call fixture_params(params, 1.)
        nthr_saved = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        call prepared(movie_a, serial, vals, shifts_serial, nfound)
        call diag_against_first('the first alignment', shifts_serial)
        call assert_true(nfound == count(hot), 'every planted pixel is found, and no other')
        call assert_true(all(pack(vals < 0.9*PLANTED, spread(hot, 3, NF))), 'a repaired pixel is no longer hot')
        call assert_true(vals(CORNER(1),CORNER(2),1) /= vals(CORNER(1),CORNER(2),2), 'a pixel is drawn anew in every frame')
        do team = 1,5,2
            !$ call omp_set_num_threads(team)
            call prepared(movie_b, found, other, shifts, nfound)
            call assert_true(any(found /= serial), 'another movie of the same geometry and pixels is repaired by other draws')
            call assert_true(any(shifts /= shifts_serial), 'and its frames start their alignment elsewhere')
            call prepared(movie_a, found, other, shifts, nfound)
            call diag_against_first('the same movie again', shifts)
            call assert_true(all(found == serial), 'a movie''s frames are the serial bits for any team and after any movie')
            call assert_true(all(shifts == shifts_serial), 'and so are its shifts')
        enddo
        ! DIAGNOSTIC, to be removed: the same movie at one thread with the heap moved by a block held meanwhile
        !$ call omp_set_num_threads(1)
        do irep = 1,6
            allocate(pad(2056 + 16*irep), source=0_int8)
            l_diag_direct = irep == 1
            call prepared(movie_a, found, other, shifts, nfound)
            l_diag_direct = .false.
            call diag_against_first('the same movie over a held block', shifts)
            deallocate(pad)
        enddo
        !$ call omp_set_num_threads(nthr_saved)
        call prepared(string('./')//movie_a, found, other, shifts, nfound)
        call diag_against_first('the same movie by another path', shifts)
        call assert_true(all(found == serial) .and. all(shifts == shifts_serial), 'the folder of a movie does not reach its draws')
        call prepared(movie_b, found, other, shifts, nfound)
        call assert_true(all(pack(abs(other - vals) < SAME, spread(.not. drawn, 3, NF))), &
            &'another movie changes no sound pixel and no median')
        call assert_true(count(pack(abs(other - vals) > SAME, spread(drawn, 3, NF))) > (9 * NF * count(drawn)) / 10, &
            &'and it draws the drawn pixels anew')
        call del_file(movie_a)
        call del_file(movie_b)

      contains

        ! the movie's frames after the repair, as spectra and as pixels, the shifts of their alignment as whole
        ! frames, and the number of outliers found
        subroutine prepared( movie, spectra, pixels, drift, noutliers )
            class(string), intent(in)  :: movie
            complex,       intent(out) :: spectra(NX/2+1,NY,NF)
            real,          intent(out) :: pixels(NX,NY,NF), drift(NF,2)
            integer,       intent(out) :: noutliers
            class(movie_stack), allocatable, target :: stack
            allocate(stack)
            call stack%new(params, movie, 1., 300.)
            call stack%align(50.)
            noutliers = size(stack%pos_outliers, 2)
            drift     = stack%shifts
            spectra   = stack%spectra
            ! DIAGNOSTIC, to be removed: where the movie's arrays were, what the aligner counted, its weights' bits
            ncalls = ncalls + 1
            write(*,'(A,I0,A,A,A,I0,A,3(1X,I0))') 'DIAG call ', ncalls, ' ', movie%to_char(), ', threads ', &
                &omp_get_max_threads(), ', spectra, shifts, weights at (bytes into a block of 64)', &
                &modulo(transfer(c_loc(stack%spectra), 0_c_intptr_t), 64_c_intptr_t), &
                &modulo(transfer(c_loc(stack%shifts), 0_c_intptr_t), 64_c_intptr_t), &
                &modulo(transfer(c_loc(stack%frameweights), 0_c_intptr_t), 64_c_intptr_t)
            write(*,'(A,I0,A,9(1X,I0))') 'DIAG call ', ncalls, ' counts', stack%bench%counts_global
            write(*,'(A,I0,A,6(1X,Z8.8))') 'DIAG call ', ncalls, ' weights', transfer(stack%frameweights, [0])
            write(*,'(A,I0,A,12(1X,Z8.8))') 'DIAG call ', ncalls, ' shifts ', transfer(drift, [0])
            if( l_diag_direct ) call diag_direct(stack)
            call ifft_stack(stack%spectra, pixels)
            call stack%kill
        end subroutine prepared

        ! DIAGNOSTIC, to be removed: a later alignment's shifts against the first one's
        subroutine diag_against_first( label, drift )
            character(len=*), intent(in) :: label
            real,             intent(in) :: drift(NF,2)
            write(*,'(A,I0,A,A,A,I0,A,ES10.3,A,ES10.3)') 'DIAG call ', ncalls, ' ', label, ': shifts of other bits ', &
                &count(drift /= shifts_serial), ' of 12, largest difference (px) ', maxval(abs(drift - shifts_serial)), &
                &', largest shift ', maxval(abs(drift))
        end subroutine diag_against_first

        ! DIAGNOSTIC, to be removed: the aligner alone on the movie's spectra, copied to where they start 0, 8, 16 and
        ! 24 bytes into a block of 16, and once more at 0
        subroutine diag_direct( stack )
            class(movie_stack), intent(in) :: stack
            integer, parameter :: OFFSETS(5) = [0,1,2,3,0]
            type(motion_align_batch) :: aligner
            complex, allocatable, target :: buf(:)
            complex, pointer, contiguous :: p(:,:,:)
            real    :: first(NF,2), drift(NF,2)
            integer :: ioff, off, n
            n = size(stack%spectra)
            allocate(buf(n+4), source=cmplx(0.,0.))
            do ioff = 1,size(OFFSETS)
                off = OFFSETS(ioff)
                buf(off+1:off+n) = reshape(stack%spectra, [n])
                p(1:size(stack%spectra,1),1:size(stack%spectra,2),1:stack%nframes) => buf(off+1:off+n)
                call aligner%new(params, stack%ldim_scaled, stack%smpd_frames, stack%nframes, reshape([1,1], [2,1]), stack%hp, 50., &
                    &stack%fixed_frame, FITSHIFTS)
                call aligner%align(p, rnd_scope_key(stack%draw_seed, RND_PROG_MOTION, RND_PASS_GLOBAL, stack%draw_movie))
                call aligner%get_shifts(1, drift)
                if( ioff == 1 ) first = drift
                write(*,'(A,I0,A,I0,A,9(1X,I0))') 'DIAG aligner alone ', ioff, ', spectra at (bytes into a block of 64) ', &
                    &modulo(transfer(c_loc(p), 0_c_intptr_t), 64_c_intptr_t), ', counts', aligner%get_counts()
                write(*,'(A,I0,A,12(1X,Z8.8))') 'DIAG aligner alone ', ioff, ' shifts ', transfer(drift, [0])
                write(*,'(A,I0,A,I0,A,ES10.3)') 'DIAG aligner alone ', ioff, ': shifts of other bits than its first run ', &
                    &count(drift /= first), ' of 12, largest difference (px) ', maxval(abs(drift - first))
                call aligner%kill
            enddo
            deallocate(buf)
        end subroutine diag_direct

        ! DIAGNOSTIC, to be removed: the processor's name and the instruction sets that change the compiled loops
        subroutine diag_processor
            character(len=4096) :: line
            integer             :: funit, ios
            logical             :: named, flagged
            named   = .false.
            flagged = .false.
            open(newunit=funit, file='/proc/cpuinfo', status='old', action='read', iostat=ios)
            if( ios /= 0 )then
                write(*,'(A)') 'DIAG processor: no /proc/cpuinfo'
                return
            endif
            do
                read(funit,'(A)',iostat=ios) line
                if( ios /= 0 ) exit
                if( .not. named )then
                    if( index(line, 'model name') == 1 )then
                        write(*,'(A,A)') 'DIAG processor: ', trim(line)
                        named = .true.
                    endif
                endif
                if( .not. flagged )then
                    if( index(line, 'flags') == 1 )then
                        write(*,'(A,4(1X,L1))') 'DIAG processor: avx2, fma, avx512f, avx512vl', index(line, ' avx2') > 0, &
                            &index(line, ' fma') > 0, index(line, ' avx512f') > 0, index(line, ' avx512vl') > 0
                        flagged = .true.
                    endif
                endif
                if( named .and. flagged ) exit
            enddo
            close(funit)
        end subroutine diag_processor

    end subroutine test_repair_draws

    ! A scene in closed form drifts as one by a planted track, under noise. The alignment of the whole frames
    ! finds the track, and the frames shifted by minus their shifts sum to the scene at rest: with the shift's
    ! sign wrong the sum would smear the scene over twice the drift
    subroutine test_drift_removed()
        integer,            parameter           :: NX = 160, NY = 128, NF = 8, FIXED = 4, NWAVES = 32, MARGIN = 8
        real(dp),           parameter           :: FMIN = 0.03_dp, FMAX = 0.17_dp, NOISE = 0.2_dp
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: sum_forctf(:,:,:)
        type(motion_scene) :: scene
        type(image)        :: intg, forctf
        type(string)       :: movie
        real(dp)           :: dx(NX,NY), dy(NX,NY), sxy, sxx, syy
        real               :: vals(NX,NY,NF), rest(NX,NY), drift(NF,2)
        integer            :: iframe
        write(*,'(A)') 'test_drift_removed'
        allocate(params, stack)
        call fixture_params(params, 1.)
        call scene%new(NWAVES, FMIN, FMAX, 91)
        do iframe = 1,NF
            drift(iframe,:) = [0.6, -0.35]*real(iframe-FIXED)
            dx = real(drift(iframe,1),dp)
            dy = real(drift(iframe,2),dp)
            call scene%frame(dx, dy, NOISE, vals(:,:,iframe))
        end do
        dx = 0._dp
        dy = 0._dp
        call scene%frame(dx, dy, 0._dp, rest)
        call scene%kill
        movie = 'tmp_movie_stack_drift.mrc'
        call write_movie(movie, vals)
        call stack%new(params, movie, 1., 300.)
        call stack%align(-1.)
        call assert_int(FIXED, stack%fixed_frame, 'the central frame is the fixed one')
        call assert_true(maxval(abs(stack%shifts - drift)) < 0.1, 'the alignment of the whole frames finds the planted drift')
        call stack%shift_frames
        call stack%sum_shifted(intg, forctf)
        sum_forctf = forctf%get_rmat()
        sxy = sum(real(sum_forctf(1+MARGIN:NX-MARGIN,1+MARGIN:NY-MARGIN,1),dp)*real(rest(1+MARGIN:NX-MARGIN,1+MARGIN:NY-MARGIN),dp))
        sxx = sum(real(sum_forctf(1+MARGIN:NX-MARGIN,1+MARGIN:NY-MARGIN,1),dp)**2)
        syy = sum(real(rest(1+MARGIN:NX-MARGIN,1+MARGIN:NY-MARGIN),dp)**2)
        call assert_true(sxy/sqrt(sxx*syy) > 0.98_dp, 'the frames shifted by minus their shifts sum to the scene at rest')
        call stack%kill
        call intg%kill
        call forctf%kill
        call del_file(movie)
    end subroutine test_drift_removed

    ! The whole frames are aligned at the sampling the crop left them with, which is not the native one over the
    ! scale where the scaled size was rounded (130 pixels at 0.75 become 98). The stack's shifts and weights are
    ! the bits of an aligner given the frames' own sampling, and not those of one given the sampling of the sums
    subroutine test_whole_frame_sampling()
        integer,            parameter           :: NX = 130, NY = 96, NF = 8, FIXED = 4, NWAVES = 32
        real(dp),           parameter           :: FMIN = 0.03_dp, FMAX = 0.17_dp, NOISE = 0.2_dp
        real,               parameter           :: SCALE = 0.75, BFAC = 50.
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        type(motion_align_batch) :: aligner
        type(motion_scene)       :: scene
        type(string)             :: movie
        real(dp)                 :: dx(NX,NY), dy(NX,NY)
        real                     :: vals(NX,NY,NF), shifts(NF,2), weights(NF), smpd
        integer                  :: iframe, icase
        logical                  :: same
        write(*,'(A)') 'test_whole_frame_sampling'
        allocate(params, stack)
        call fixture_params(params, SCALE)
        call scene%new(NWAVES, FMIN, FMAX, 91)
        do iframe = 1,NF
            dx = real(0.6*real(iframe-FIXED),dp)
            dy = real(-0.35*real(iframe-FIXED),dp)
            call scene%frame(dx, dy, NOISE, vals(:,:,iframe))
        end do
        call scene%kill
        movie = 'tmp_movie_stack_sampling.mrc'
        call write_movie(movie, vals)
        call stack%new(params, movie, 1., 300.)
        call stack%align(BFAC)
        call assert_true(abs(stack%smpd_frames - real(NX)/98.) < 1.e-5 .and. abs(stack%smpd_scaled - 1./SCALE) < 1.e-5, &
            &'the frames are sampled at 130/98 of the native pixel, the sums at 1/0.75')
        do icase = 1,2
            smpd = merge(stack%smpd_frames, stack%smpd_scaled, icase == 1)
            call aligner%new(params, stack%ldim_scaled, smpd, NF, reshape([1,1], [2,1]), stack%hp, BFAC, stack%fixed_frame, FITSHIFTS)
            call aligner%align(stack%spectra, rnd_scope_key(stack%draw_seed, RND_PROG_MOTION, RND_PASS_GLOBAL, stack%draw_movie))
            call aligner%get_shifts(1, shifts)
            call aligner%get_weights(1, weights)
            call aligner%kill
            same = all(shifts == stack%shifts) .and. all(weights == stack%frameweights)
            if( icase == 1 )then
                call assert_true(same, 'the whole frames are aligned at the sampling of the frames')
            else
                call assert_true(.not. same, 'which the sampling of the sums does not reproduce')
            endif
        end do
        call stack%kill
        call del_file(movie)
    end subroutine test_whole_frame_sampling

    ! A movie of a scene under noise, scaled, dose-weighted and corrected as production does it, on both
    ! integration paths: the two sums of a forced team are the serial bits
    subroutine test_any_team()
        integer,            parameter           :: NX = 160, NY = 128, NF = 6, NPATCH(2) = [2,2]
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: serial(:,:,:,:), found(:,:,:)
        type(image)  :: frame, scene, intg, forctf
        type(string) :: movie, plot
        real         :: rmsd(2)
        integer      :: iframe, ipath, team, nthr_saved
        write(*,'(A)') 'test_any_team'
        allocate(params, stack)
        call fixture_params(params, 0.8)
        params%l_dose_weight = .true.
        params%total_dose    = 30.
        call set_fixed_seed(20261231)
        movie = 'tmp_movie_stack_team.mrc'
        call frame%new([NX,NY,1], 1., wthreads=.false.)
        call scene%new([NX,NY,1], 1., wthreads=.false.)
        call scene%gauran(0., 1.)
        do iframe = 1,NF
            call frame%gauran(0., 0.5)
            call frame%add(scene)
            call frame%write(movie, iframe, del_if_exists=(iframe == 1))
        end do
        call frame%kill
        call scene%kill
        nthr_saved = omp_get_max_threads()
        do team = 1,3,2
            !$ call omp_set_num_threads(team)
            do ipath = 1,2
                call stack%new(params, movie, 1., 300.)
                call stack%align(-1.)
                call stack%shift_frames
                if( ipath == 1 )then
                    call stack%sum_shifted(intg, forctf)
                else
                    plot = 'tmp_movie_stack_team_shifts.eps'
                    call stack%align_patches(-1., NPATCH, plot, rmsd)
                    call stack%sum_warped(intg, forctf)
                    call del_file('tmp_movie_stack_team_shifts.eps')
                    call del_file('tmp_movie_stack_team_shifts.pdf')
                endif
                if( team == 1 )then
                    found = intg%get_rmat()
                    if( .not. allocated(serial) ) allocate(serial(size(found,1),size(found,2),2,2))
                    serial(:,:,1,ipath) = found(:,:,1)
                    found = forctf%get_rmat()
                    serial(:,:,2,ipath) = found(:,:,1)
                else
                    found = intg%get_rmat()
                    call assert_true(all(found(:,:,1) == serial(:,:,1,ipath)), 'the weighted sum of a team of three is the serial bits')
                    found = forctf%get_rmat()
                    call assert_true(all(found(:,:,1) == serial(:,:,2,ipath)), 'and so is the sum for the CTF')
                endif
            end do
        end do
        !$ call omp_set_num_threads(nthr_saved)
        call assert_true(any(serial(:,:,1,1) /= serial(:,:,1,2)) .and. maxval(serial) > minval(serial), &
            &'the two paths sum differently, and the sums are not constant')
        call stack%kill
        call intg%kill
        call forctf%kill
        call del_file(movie)
    end subroutine test_any_team

    ! Identical constant frames with uniform weights: the sum for the CTF is the constant, and so is the weighted
    ! sum without dose weighting; with it the weighted sum is the constant over the square root of the frame
    ! count. Through the sums of the frames shifted as a whole and of the frames warped by a patch model
    subroutine test_constant_frames()
        integer,            parameter           :: NX = 128, NY = 96, NF = 6, NPATCH(2) = [3,2]
        real,               parameter           :: VAL = 3.5, REL_TOL = 1.e-5
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: sum_intg(:,:,:), sum_forctf(:,:,:)
        type(image)  :: intg, forctf
        type(string) :: movie, plot
        real         :: vals(NX,NY,NF), rmsd(2), expected
        integer      :: idose, ipath
        write(*,'(A)') 'test_constant_frames'
        allocate(params, stack)
        call fixture_params(params, 1.)
        vals  = VAL
        movie = 'tmp_movie_stack_constant.mrc'
        call write_movie(movie, vals)
        do idose = 1,2
            params%l_dose_weight = idose == 2
            params%total_dose    = merge(30., 0., idose == 2)
            expected             = merge(VAL/sqrt(real(NF)), VAL, idose == 2)
            do ipath = 1,2
                call stack%new(params, movie, 1., 300.)
                call stack%align(-1.)
                call assert_true(all(abs(stack%frameweights - 1./real(NF)) < 1.e-6), 'frames without signal get uniform weights')
                call stack%shift_frames
                if( ipath == 1 )then
                    call stack%sum_shifted(intg, forctf)
                    call assert_int(2, stack%ntransforms(SCALED), 'the sums of shifted frames take one inverse transform each')
                else
                    plot = 'tmp_movie_stack_constant_shifts.eps'
                    call stack%align_patches(-1., NPATCH, plot, rmsd)
                    call stack%sum_warped(intg, forctf)
                    ! the plot's name came back ending in a null character, or as that of a PDF made from it
                    call del_file('tmp_movie_stack_constant_shifts.eps')
                    call del_file('tmp_movie_stack_constant_shifts.pdf')
                    call assert_int(idose*NF, stack%ntransforms(SCALED), &
                        &'the sums of warped frames take one inverse transform a frame, and one more with dose weighting')
                endif
                sum_intg   = intg%get_rmat()
                sum_forctf = forctf%get_rmat()
                call assert_true(maxval(abs(sum_forctf - VAL)) <= REL_TOL*VAL, 'the sum for the CTF of constant frames is the constant')
                if( idose == 1 )then
                    call assert_true(maxval(abs(sum_intg - expected)) <= REL_TOL*VAL, 'without dose weighting the weighted sum is the constant')
                else
                    call assert_true(maxval(abs(sum_intg - expected)) <= REL_TOL*VAL, &
                        &'with dose weighting the weighted sum is the constant over the square root of the frame count')
                endif
            end do
        end do
        call stack%kill
        call intg%kill
        call forctf%kill
        call del_file(movie)
    end subroutine test_constant_frames

    ! The frame's weight of the exposure filter at a spatial frequency (1/A): exp(-dose/(2 Ne)) to the power of
    ! the frames before it, Ne = 0.245 f^-1.665 + 2.81 e/A2, the squared weights of the nframes summing to one
    pure function dose_weight( freq, dose_per_frame, iframe, nframes ) result( q )
        real(dp), intent(in) :: freq, dose_per_frame
        integer,  intent(in) :: iframe, nframes
        real(dp) :: q, r, sumsq
        integer  :: j
        r     = exp(-dose_per_frame/(2._dp*(0.245_dp*freq**(-1.665_dp) + 2.81_dp)))
        sumsq = 0._dp
        do j = 1,nframes
            sumsq = sumsq + r**(2*(j-1))
        end do
        q = r**(iframe-1)/sqrt(sumsq)
    end function dose_weight

    ! The field control. A scene of three cosines is seen through a field that grows with time: a strain about
    ! the frame's centre that adds whole cycles a frame, so that every frame is a sum of three cosines of whole
    ! cycles too and its dose-weighted form is known in closed form. The model is the field's inverse to third
    ! order in time. The two sums are the frames' closed forms read at the model's positions, to the error of the
    ! bilinear interpolation; the sums of the frames shifted as a whole are the closed forms themselves
    subroutine test_field_control()
        integer, parameter :: LDIM(2) = [384,320], NF = 4, FIXED = 2, NWAVES = 3
        ! a wave's cycles a frame along x and y, and what a frame of time adds to them
        integer,            parameter           :: CYCLES(2,NWAVES) = reshape([12,0, 0,10, 12,10], [2,NWAVES])
        integer,            parameter           :: GROWTH(2,NWAVES) = reshape([1,0, 0,1, 1,1], [2,NWAVES])
        real(dp),           parameter           :: AMP(NWAVES) = [1._dp, 0.8_dp, 0.6_dp], PHASE(NWAVES) = [0.3_dp, 1.1_dp, 2._dp]
        real,               parameter           :: WEIGHTS(NF) = [0.1, 0.2, 0.3, 0.4], SMPD = 0.3, DOSE = 80., SLACK = 1.e-4
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: vals(:,:,:), sum_intg(:,:,:), sum_forctf(:,:,:)
        type(image) :: intg, forctf
        real(dp)    :: coeffs(18,2), strain(2), power, q(NWAVES,NF), bound(NWAVES,NF), u, v, xn, yn, t, px, py
        real(dp)    :: e_forctf, e_intg, tol_forctf, tol_intg, err_forctf, err_intg, reach
        integer     :: i, j, k, iframe, p, margin
        write(*,'(A)') 'test_field_control'
        allocate(params, stack, vals(LDIM(1),LDIM(2),NF))
        call fixture_params(params, 1.)
        params%l_dose_weight = .true.
        ! the frames, and for every wave and frame its dose weight and the bound of its interpolation error
        do iframe = 1,NF
            do j = 1,LDIM(2)
                do i = 1,LDIM(1)
                    vals(i,j,iframe) = real(sum([(wave(k, iframe, real(i,dp), real(j,dp)), k=1,NWAVES)]))
                end do
            end do
            do k = 1,NWAVES
                ! its cycles a pixel along x and y
                u = real(CYCLES(1,k) + (iframe-FIXED)*GROWTH(1,k),dp)/real(LDIM(1),dp)
                v = real(CYCLES(2,k) + (iframe-FIXED)*GROWTH(2,k),dp)/real(LDIM(2),dp)
                q(k,iframe)     = dose_weight(sqrt(u*u + v*v)/real(SMPD,dp), real(DOSE/real(NF),dp), iframe, NF)
                bound(k,iframe) = AMP(k)*PI_DP**2*(u*u + v*v)/2._dp
            end do
        end do
        ! The field is t*strain*(position - centre) on each axis, the strain a wave's growth over its cycles. The
        ! model's displacement is its inverse to third order: (t*strain - (t*strain)^2 + (t*strain)^3)*(position - centre)
        strain = [real(GROWTH(1,1),dp)/real(CYCLES(1,1),dp), real(GROWTH(2,2),dp)/real(CYCLES(2,2),dp)]
        coeffs = 0._dp
        reach  = 0._dp
        do p = 1,3
            power = (-1._dp)**(p+1) * strain(1)**p
            coeffs(p,1)   = -0.5_dp*power
            coeffs(3+p,1) = power*real(LDIM(1)-1,dp)
            power = (-1._dp)**(p+1) * strain(2)**p
            coeffs(p,2)   = -0.5_dp*power
            coeffs(9+p,2) = power*real(LDIM(2)-1,dp)
        end do
        do iframe = 1,NF
            t     = real(iframe-FIXED,dp)
            reach = max(reach, abs(planted_field(coeffs(:,1), 0.5_dp, 0._dp, t)), abs(planted_field(coeffs(:,2), 0._dp, 0.5_dp, t)))
        end do
        margin = ceiling(reach) + 2
        call assert_true(reach > 10._dp .and. 2*margin < minval(LDIM)/2, 'the field moves the frame''s edge by more than ten pixels')
        ! the frames warped by the model
        call bare_stack
        allocate(stack%frames(LDIM(1),LDIM(2),NF), stack%patches)
        call ifft_stack(stack%spectra, stack%frames)
        call stack%patches%new(params, [2,2])
        call stack%patches%set_fixed_frame(FIXED)
        call stack%patches%set_interp_fixed_frame(FIXED)
        call stack%patches%set_poly_coeffs(coeffs)
        call stack%sum_warped(intg, forctf)
        sum_intg   = intg%get_rmat()
        sum_forctf = forctf%get_rmat()
        tol_forctf = sum(bound)/real(NF,dp) + SLACK
        tol_intg   = sum(matmul(q*bound, real(WEIGHTS,dp))) + SLACK
        err_forctf = 0._dp
        err_intg   = 0._dp
        do j = 1+margin,LDIM(2)-margin
            do i = 1+margin,LDIM(1)-margin
                xn       = real(i-1,dp)/real(LDIM(1)-1,dp) - 0.5_dp
                yn       = real(j-1,dp)/real(LDIM(2)-1,dp) - 0.5_dp
                e_forctf = 0._dp
                e_intg   = 0._dp
                do iframe = 1,NF
                    t  = real(iframe-FIXED,dp)
                    px = real(i,dp) - planted_field(coeffs(:,1), xn, yn, t)
                    py = real(j,dp) - planted_field(coeffs(:,2), xn, yn, t)
                    do k = 1,NWAVES
                        e_forctf = e_forctf + wave(k, iframe, px, py)/real(NF,dp)
                        e_intg   = e_intg   + real(WEIGHTS(iframe),dp)*q(k,iframe)*wave(k, iframe, px, py)
                    end do
                end do
                err_forctf = max(err_forctf, abs(real(sum_forctf(i,j,1),dp) - e_forctf))
                err_intg   = max(err_intg,   abs(real(sum_intg(i,j,1),dp)   - e_intg))
            end do
        end do
        call assert_true(tol_intg < 0.02_dp .and. tol_forctf < 0.02_dp, 'the interpolation error is a fiftieth of a wave''s amplitude at most')
        call assert_true(err_forctf <= tol_forctf, 'the sum for the CTF is the frames read at the model''s positions, each a frame-count-th')
        call assert_true(err_intg <= tol_intg, 'the weighted sum is the dose-weighted frames read at the model''s positions, times the frames'' weights')
        ! the frames shifted as a whole (here by nothing): no interpolation, the closed forms themselves
        call bare_stack
        call stack%sum_shifted(intg, forctf)
        sum_intg   = intg%get_rmat()
        sum_forctf = forctf%get_rmat()
        err_forctf = 0._dp
        err_intg   = 0._dp
        do j = 1,LDIM(2),3
            do i = 1,LDIM(1),3
                e_forctf = 0._dp
                e_intg   = 0._dp
                do iframe = 1,NF
                    do k = 1,NWAVES
                        e_forctf = e_forctf + wave(k, iframe, real(i,dp), real(j,dp))/real(NF,dp)
                        e_intg   = e_intg   + real(WEIGHTS(iframe),dp)*q(k,iframe)*wave(k, iframe, real(i,dp), real(j,dp))
                    end do
                end do
                err_forctf = max(err_forctf, abs(real(sum_forctf(i,j,1),dp) - e_forctf))
                err_intg   = max(err_intg,   abs(real(sum_intg(i,j,1),dp)   - e_intg))
            end do
        end do
        call assert_true(err_forctf <= SLACK, 'the sum for the CTF of shifted frames is their mean')
        call assert_true(err_intg <= SLACK, 'the weighted sum of shifted frames is the sum of the dose-weighted frames times their weights')
        call stack%kill
        call intg%kill
        call forctf%kill

      contains

        ! wave k of frame iframe at pixel position (x,y): the scene's wave seen through the field of that frame
        pure function wave( k, iframe, x, y ) result( val )
            integer,  intent(in) :: k, iframe
            real(dp), intent(in) :: x, y
            real(dp) :: val, t
            t   = real(iframe-FIXED,dp)
            val = AMP(k)*cos(2._dp*PI_DP*(real(CYCLES(1,k),dp)*(x-1._dp)/real(LDIM(1),dp) + real(CYCLES(2,k),dp)*(y-1._dp)/real(LDIM(2),dp) &
                &+ t*(real(GROWTH(1,k),dp)*(x-1._dp-0.5_dp*real(LDIM(1),dp))/real(LDIM(1),dp) &
                &+ real(GROWTH(2,k),dp)*(y-1._dp-0.5_dp*real(LDIM(2),dp))/real(LDIM(2),dp))) + PHASE(k))
        end function wave

        ! a stack that holds the frames' spectra and what the sums read, without a movie file
        subroutine bare_stack
            call stack%kill
            stack%p_ptr       => params
            stack%nframes     = NF
            stack%ldim_scaled = LDIM
            stack%smpd_scaled = SMPD
            stack%smpd_frames = SMPD
            stack%total_dose  = DOSE
            stack%kv          = 300.
            stack%ntransforms = 0
            stack%frameweights = WEIGHTS
            call spectra_of(vals, stack%spectra)
        end subroutine bare_stack

    end subroutine test_field_control

end submodule simple_movie_stack_tester
