!@descr: unit tests for one movie as a stack (simple_movie_stack): the reduction, the repair's draws, the sampling the whole frames are aligned at, and the two sums against closed forms
! Small movies are written, read and corrected as production does it. A scaled frame's spectrum is held against
! the Fourier components of the native pixels; the repair and the alignment against their serial bits; the sums
! against constant frames, and against frames of a few cosines seen through a field that grows with time. The
! planted movie's motion, stated in native pixels, comes back from the correction, and a sum keeps its finest waves.
submodule (simple_movie_stack) simple_movie_stack_tester
!$ use omp_lib,                    only: omp_get_max_threads, omp_set_num_threads
use simple_fileio,                 only: del_file
use simple_type_defs,              only: CORRW_CRIT
use simple_motion_correct_utils,   only: apply_patch_poly, pix2polycoords
use simple_test_motion_fixture,    only: motion_scene, planted_movie, planted_field, dft_component, spectra_of
use simple_test_utils,             only: assert_true, assert_int, assert_real, set_fixed_seed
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
        call test_constant_frames(1.)
        call test_constant_frames(0.7)
        call test_equal_sizes_sum()
        call test_padded_frames()
        call test_field_control()
        call test_origin_kept()
        call test_round_trip()
        call test_amplitude_by_shell()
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

    ! A work frame's half spectrum is the Fourier components of the native frame padded with its mean (130 x 94
    ! pixels to 140 x 96), the origin at the padded grid's centre pixel, cut to the work grid; its sampling is the
    ! native one times the padded size over the work size. Batches of seven, three and one frame give the same bytes
    subroutine test_reduction()
        integer, parameter :: NX = 130, NY = 94, NF = 7, PER_BATCH(3) = [7,3,1], STRIDE = 53
        ! by hand: 140 and 96 are products of 2, 3, 5 and 7; 140 x 0.75 = 105 lands on 104, worked on at 108; the
        ! native frame's share of 104 x 72 is 96 x 70 pixels
        integer,            parameter           :: PADDED(2) = [140,96], GRID(2) = [108,72], SUMS(2) = [104,72], SHARE(2) = [96,70]
        real,               parameter           :: SCALE = 0.75, REL_TOL = 2.e-5
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        complex,            allocatable         :: whole(:,:,:)
        real,               allocatable         :: sum_whole(:,:,:), sum_found(:,:,:), rmat(:,:,:)
        type(image)    :: frame, mic
        type(string)   :: movie
        complex(dp)    :: oracle
        real(dp)       :: err, top, err_mean
        real           :: vals(NX,NY,NF), wide(PADDED(1),PADDED(2))
        integer(int64) :: bytes_frame
        integer        :: iframe, icase, h, k, kphys, n, nthr_saved
        write(*,'(A)') 'test_reduction'
        nthr_saved = omp_get_max_threads()
        allocate(params, stack)
        call fixture_params(params, SCALE)
        call set_fixed_seed(20261231)
        call frame%new([NX,NY,1], 1., wthreads=.false.)
        do iframe = 1,NF
            ! noise about a mean of its own size, which the padding has to carry
            call frame%gauran(1., 1.)
            rmat = frame%get_rmat()
            vals(:,:,iframe) = rmat(:NX,:NY,1)
        end do
        call frame%kill
        movie = 'tmp_movie_stack_reduction.mrc'
        call write_movie(movie, vals)
        do icase = 1,size(PER_BATCH)
            ! the bound that lets a batch hold this many frames: the bytes of one, and half as much
            bytes_frame       = 4_int64*NX*NY + 8_int64*(NX/2+1)*NY + 8_int64*(GRID(1)/2+1)*GRID(2)
            stack%batch_bytes = PER_BATCH(icase)*bytes_frame + bytes_frame/2
            !$ call omp_set_num_threads(icase)
            call stack%new(params, movie, 1., 300.)
            call stack%plain_sum(mic)
            call assert_int(PER_BATCH(icase), stack%nframes_batch, 'the byte bound sets the native frames of a batch')
            call assert_int(NF, stack%ntransforms(AT_PADDED), 'a native frame is transformed once')
            if( icase == 1 )then
                whole     = stack%spectra
                sum_whole = mic%get_rmat()
                call assert_true(all(shape(whole) == [GRID(1)/2+1,GRID(2),NF]) .and. all(stack%ldim_work == GRID) .and. &
                    &all(stack%ldim_padded == PADDED) .and. all(stack%ldim_out == SUMS) .and. all(stack%ldim_mic == SHARE), &
                    &'the frame is padded to 140 x 96, worked on at 108 x 72, summed at 104 x 72 and delivered at 96 x 70')
                call assert_true(all(shape(sum_whole) == [SHARE(1),SHARE(2),1]), 'a sum is trimmed to the native frame''s share of the output')
                call assert_true(all(abs(stack%smpd_work - real(PADDED)/real(GRID)) < 1.e-6) .and. abs(stack%get_smpd() - 1./SCALE) < 1.e-6, &
                    &'a work frame is sampled at the native sampling times the padded size over the work size of each axis')
                err      = 0._dp
                top      = 0._dp
                err_mean = 0._dp
                n        = 0
                do iframe = 1,NF,3
                    ! the frame as the reduction sees it: its mean beyond its last column and its last row
                    wide         = real(sum(real(vals(:,:,iframe),dp))/real(NX*NY,dp))
                    wide(:NX,:NY) = vals(:,:,iframe)
                    ! the zero frequency apart: it is a hundred times the others and would hide their errors
                    oracle   = dft_component(wide, PADDED(1)/2+1, PADDED(2)/2+1, 0, 0)
                    err_mean = max(err_mean, abs(cmplx(whole(1,1,iframe),kind=dp) - oracle)/abs(oracle))
                    do kphys = 1,size(whole,2)
                        k = kphys - 1 - merge(size(whole,2), 0, kphys - 1 >= size(whole,2)/2)
                        do h = 0,size(whole,1)-1
                            n = n + 1
                            if( mod(n,STRIDE) /= 0 .or. (h == 0 .and. k == 0) ) cycle
                            oracle = dft_component(wide, PADDED(1)/2+1, PADDED(2)/2+1, h, k)
                            err    = max(err, abs(cmplx(whole(h+1,kphys,iframe),kind=dp) - oracle))
                            top    = max(top, abs(oracle))
                        end do
                    end do
                end do
                call assert_true(top > 0._dp .and. err <= REL_TOL*top, &
                    &'a work frame''s spectrum is the Fourier components of the frame padded with its mean, the origin at the padded centre pixel')
                call assert_true(err_mean <= real(REL_TOL,dp), 'and its zero frequency is the mean of the frame, which the padding keeps')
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
                call aligner%new(params, stack%ldim_work, stack%smpd_work, real(1._dp/stack%native_per_work()), stack%nframes, &
                    &reshape([1,1], [2,1]), stack%hp, 50., stack%fixed_frame, FITSHIFTS)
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
    ! scale (130 pixels padded to 140 are worked on at 108). The stack's shifts and weights are the bits of an
    ! aligner given the frames' own sampling, and not those of one given the sampling of the sums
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
        real                     :: vals(NX,NY,NF), shifts(NF,2), weights(NF), smpd(2), movie_pixel(2)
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
        call assert_true(abs(stack%smpd_work(1) - 140./108.) < 1.e-5 .and. abs(stack%smpd_scaled - 1./SCALE) < 1.e-5, &
            &'the frames are sampled at 140/108 of the native pixel along x, the sums at 1/0.75')
        do icase = 1,2
            smpd        = merge(stack%smpd_work, [stack%smpd_scaled,stack%smpd_scaled], icase == 1)
            movie_pixel = real(stack%ldim_work)/real(stack%ldim_padded)
            call aligner%new(params, stack%ldim_work, smpd, movie_pixel, NF, reshape([1,1], [2,1]), stack%hp, BFAC, stack%fixed_frame, FITSHIFTS)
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
    ! count. Through the sums of the frames shifted as a whole and of the frames warped by a patch model, for a
    ! movie scaled to 0.7 (frames of 90 x 70 pixels, sums of 90 x 68) and for one that is not scaled
    subroutine test_constant_frames( scale )
        real, intent(in) :: scale
        integer,            parameter           :: NX = 128, NY = 96, NF = 6, NPATCH(2) = [3,2]
        real,               parameter           :: VAL = 3.5, REL_TOL = 1.e-5
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: sum_intg(:,:,:), sum_forctf(:,:,:)
        type(image)  :: intg, forctf
        type(string) :: movie, plot
        real         :: vals(NX,NY,NF), rmsd(2), expected
        integer      :: idose, ipath, per_sum
        write(*,'(A)') 'test_constant_frames'
        allocate(params, stack)
        call fixture_params(params, scale)
        ! a warped sum's transforms at the work size and at the output size: one each, none where the sizes are one
        per_sum = merge(1, 0, scale < 0.99)
        vals  = VAL
        movie = 'tmp_movie_stack_constant.mrc'
        call write_movie(movie, vals)
        do idose = 1,2
            params%l_dose_weight = idose == 2
            params%total_dose    = merge(30., 0., idose == 2)
            expected             = merge(VAL/sqrt(real(NF)), VAL, idose == 2)
            do ipath = 1,2
                call stack%new(params, movie, 1., 300.)
                if( scale < 0.99 )then
                    call assert_true(all(stack%ldim_work == [90,70]) .and. all(stack%ldim_out == [90,68]), 'the scaled movie is worked on at 90 x 70 and summed at 90 x 68')
                else
                    call assert_true(all(stack%ldim_work == [NX,NY]) .and. all(stack%ldim_out == [NX,NY]), 'the movie that is not scaled keeps its size')
                endif
                call stack%align(-1.)
                call assert_true(all(abs(stack%frameweights - 1./real(NF)) < 1.e-6), 'frames without signal get uniform weights')
                call stack%shift_frames
                if( ipath == 1 )then
                    call stack%sum_shifted(intg, forctf)
                    call assert_true(stack%ntransforms(AT_OUT) == 2 .and. stack%ntransforms(AT_WORK) == 0, &
                        &'the sums of shifted frames take one inverse transform each, at the output size')
                else
                    plot = 'tmp_movie_stack_constant_shifts.eps'
                    call stack%align_patches(-1., NPATCH, plot, rmsd)
                    call stack%sum_warped(intg, forctf)
                    ! the plot's name came back ending in a null character, or as that of a PDF made from it
                    call del_file('tmp_movie_stack_constant_shifts.eps')
                    call del_file('tmp_movie_stack_constant_shifts.pdf')
                    call assert_int(idose*NF + 2*per_sum, stack%ntransforms(AT_WORK), &
                        &'the warped sums take an inverse a frame at the work size, one more with dose weighting, and a forward transform each where the output is smaller')
                    call assert_int(2*per_sum, stack%ntransforms(AT_OUT), 'and one inverse transform each at the output size, none where it is the work size')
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

    ! Where the work grid is the output grid a warped sum is the warp's own pixels, bit for bit, and no transform is
    ! taken for it, whether the micrograph is all of it or its first pixels; a stack of the same frames whose
    ! output is two pixels narrower takes the pair, and its sum is not those pixels cut
    subroutine test_equal_sizes_sum()
        integer,            parameter           :: LDIM(2) = [96,80], NF = 3, FIXED = 2, NWAVES = 16
        real(dp),           parameter           :: FMIN = 0.03_dp, FMAX = 0.2_dp
        real,               parameter           :: WEIGHTS(NF) = [0.2, 0.5, 0.3]
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: vals(:,:,:), direct(:,:), found(:,:,:)
        type(motion_scene) :: scene
        type(image)        :: mic
        real(dp)           :: dx(LDIM(1),LDIM(2)), dy(LDIM(1),LDIM(2)), coeffs(18,2)
        integer            :: iframe, icase, out(2), share(2)
        write(*,'(A)') 'test_equal_sizes_sum'
        allocate(params, stack, vals(LDIM(1),LDIM(2),NF), direct(LDIM(1),LDIM(2)))
        call fixture_params(params, 1.)
        call scene%new(NWAVES, FMIN, FMAX, 37)
        dx = 0._dp
        dy = 0._dp
        do iframe = 1,NF
            call scene%frame(dx, dy, 0._dp, vals(:,:,iframe))
        end do
        call scene%kill
        ! a motion of a fraction of a pixel a frame: its terms t, x*t and y*t
        coeffs = 0._dp
        coeffs([1,4,10],1) = [0.3_dp, 0.4_dp, -0.2_dp]
        coeffs([1,4,10],2) = [-0.25_dp, 0.15_dp, 0.35_dp]
        do icase = 1,3
            out   = LDIM - merge(2, 0, icase == 3)
            share = out - merge([6,4], [0,0], icase == 2)
            call stack%kill
            stack%p_ptr       => params
            stack%nframes     = NF
            stack%ldim        = LDIM
            stack%ldim_padded = LDIM
            stack%ldim_work   = LDIM
            stack%ldim_out    = out
            stack%ldim_mic    = share
            stack%smpd        = 1.
            stack%smpd_scaled = 1.
            stack%smpd_work   = 1.
            stack%ntransforms = 0
            allocate(stack%frames(LDIM(1),LDIM(2),NF), source=vals)
            allocate(stack%patches)
            call stack%patches%new(params, [2,2], real(LDIM-1,dp), [1.,1.])
            call stack%patches%set_fixed_frame(FIXED)
            call stack%patches%set_interp_fixed_frame(FIXED)
            call stack%patches%set_poly_coeffs(coeffs)
            call stack%sum_frames_warped(WEIGHTS, mic)
            found = mic%get_rmat()
            if( icase == 1 )then
                call stack%patches%gen_micrograph(vals, WEIGHTS, direct)
                call assert_true(all(shape(found) == [LDIM(1),LDIM(2),1]) .and. maxval(abs(direct)) > 0.5, 'the warped sum has the frames'' size and a scene in it')
                call assert_true(all(found(:,:,1) == direct), 'where the work grid is the output grid a warped sum is the warp''s pixels, bit for bit')
                call assert_true(all(stack%ntransforms == 0), 'and takes no transform')
            else if( icase == 2 )then
                call assert_true(all(shape(found) == [share(1),share(2),1]) .and. all(found(:,:,1) == direct(:share(1),:share(2))) .and. &
                    &all(stack%ntransforms == 0), 'a micrograph trimmed on its high side is the warp''s first pixels, bit for bit, without a transform')
            else
                call assert_true(all(shape(found) == [out(1),out(2),1]) .and. stack%ntransforms(AT_WORK) == 1 .and. stack%ntransforms(AT_OUT) == 1, &
                    &'where the output is smaller the sum takes a forward transform at the work size and an inverse at the output size')
                call assert_true(maxval(abs(found(:,:,1) - direct(:out(1),:out(2)))) > 1.e-3, 'and is a resampling of the warp''s pixels, not a cut of them')
            endif
        end do
        call stack%kill
        call mic%kill
    end subroutine test_equal_sizes_sum

    ! A detector of 152 x 122 pixels is padded to 160 x 126. Constant frames sum to the constant, shifted and warped:
    ! scaled, where the margin is resampled into the sum, and not. A scene on a gradient twice its size, one with a
    ! bright structure at the padded edges and one mirrored in time give their planted drift, scaled and not
    subroutine test_padded_frames()
        integer, parameter :: NX = 152, NY = 122, NF = 8, FIXED = 4, NWAVES = 32, NPATCH(2) = [3,2], PADDED(2) = [160,126]
        ! by hand at a scale of 0.75: 120 x 94.5 lands on 120 x 94, worked on at 120 x 96; the frame's share is 114 x 90
        integer,            parameter           :: GRID(2) = [120,96], SUMS(2) = [120,94], SHARE(2) = [114,90]
        real(dp),           parameter           :: FMIN = 0.03_dp, FMAX = 0.17_dp, NOISE = 0.2_dp
        real,               parameter           :: VAL = 3.5, REL_TOL = 1.e-5, STEEP = 2., BRIGHT = 8., WIDTH = 3., TOL_DRIFT = 0.1
        character(len=*),   parameter           :: CASES(4) = [character(len=44) :: 'on a gradient twice the scene', &
            &'with a bright structure at the padded edges', 'drifting one way', 'drifting the other way']
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: sum_intg(:,:,:), sum_forctf(:,:,:)
        type(motion_scene) :: scene
        type(image)        :: intg, forctf
        type(string)       :: movie, plot
        real(dp)           :: dx(NX,NY), dy(NX,NY)
        real               :: vals(NX,NY,NF), drift(NF,2), rmsd(2)
        integer            :: iscale, ipath, icase, iframe, i, j, axis
        write(*,'(A)') 'test_padded_frames'
        allocate(params, stack)
        movie = 'tmp_movie_stack_padded.mrc'
        vals  = VAL
        call write_movie(movie, vals)
        do iscale = 1,2
            call fixture_params(params, merge(1., 0.75, iscale == 1))
            do ipath = 1,2
                call stack%new(params, movie, 1., 300.)
                call stack%align(-1.)
                call stack%shift_frames
                if( ipath == 1 )then
                    call stack%sum_shifted(intg, forctf)
                else
                    plot = 'tmp_movie_stack_padded_shifts.eps'
                    call stack%align_patches(-1., NPATCH, plot, rmsd)
                    call stack%sum_warped(intg, forctf)
                    call del_file('tmp_movie_stack_padded_shifts.eps')
                    call del_file('tmp_movie_stack_padded_shifts.pdf')
                endif
                sum_intg   = intg%get_rmat()
                sum_forctf = forctf%get_rmat()
                if( iscale == 1 )then
                    call assert_true(all(stack%ldim_padded == PADDED) .and. all(stack%ldim_work == PADDED) .and. all(stack%ldim_out == PADDED) .and. &
                        &all(shape(sum_intg) == [NX,NY,1]) .and. all(shape(sum_forctf) == [NX,NY,1]), &
                        &'a padded movie that is not scaled is worked on and summed at its padded size and delivered at its own')
                else
                    call assert_true(all(stack%ldim_padded == PADDED) .and. all(stack%ldim_work == GRID) .and. all(stack%ldim_out == SUMS) .and. &
                        &all(shape(sum_intg) == [SHARE(1),SHARE(2),1]) .and. all(shape(sum_forctf) == [SHARE(1),SHARE(2),1]), &
                        &'a padded movie scaled to 0.75 is worked on at 120 x 96, summed at 120 x 94 and delivered at 114 x 90')
                endif
                call assert_true(maxval(abs(sum_forctf - VAL)) <= REL_TOL*VAL .and. maxval(abs(sum_intg - VAL)) <= REL_TOL*VAL, &
                    &'constant frames padded with their mean sum to the constant: the mean and the normalisation are kept')
            end do
        end do
        do icase = 1,size(CASES)
            call scene%new(NWAVES, FMIN, FMAX, 91)
            do iframe = 1,NF
                drift(iframe,:) = merge(-1., 1., icase == 4)*[0.6, -0.35]*real(iframe-FIXED)
                dx = real(drift(iframe,1),dp)
                dy = real(drift(iframe,2),dp)
                call scene%frame(dx, dy, NOISE, vals(:,:,iframe))
                do j = 1,NY
                    do i = 1,NX
                        if( icase == 1 ) vals(i,j,iframe) = vals(i,j,iframe) + STEEP*((real(i) + drift(iframe,1))/real(NX) + (real(j) + drift(iframe,2))/real(NY))
                        if( icase == 2 ) vals(i,j,iframe) = vals(i,j,iframe) + BRIGHT*exp(-((real(i) + drift(iframe,1) - real(NX-6))**2 + &
                            &(real(j) + drift(iframe,2) - real(NY-6))**2)/(2.*WIDTH**2))
                    end do
                end do
            end do
            call scene%kill
            call write_movie(movie, vals)
            do iscale = 1,2
                call fixture_params(params, merge(1., 0.75, iscale == 1))
                call stack%new(params, movie, 1., 300.)
                call stack%align(-1.)
                ! the shifts are in work pixels: the planted drift times the work size over the padded size
                do axis = 1,2
                    call assert_real(0., maxval(abs(stack%shifts(:,axis) - drift(:,axis)*real(stack%ldim_work(axis))/real(PADDED(axis)))), TOL_DRIFT, &
                        &'a padded scene '//trim(CASES(icase))//' gives its planted drift, scaled or not')
                end do
            end do
        end do
        call stack%kill
        call intg%kill
        call forctf%kill
        call del_file(movie)
    end subroutine test_padded_frames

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

    ! Three cosines seen through a strain that adds whole cycles a frame: every frame's dose-weighted form is known.
    ! The warped sums are the closed forms read at the model's positions (the strain's inverse to third order in
    ! time) to the bilinear error; the shifted sums are the closed forms, at the padded field's lengths too
    subroutine test_field_control()
        integer, parameter :: LDIM(2) = [384,320], NF = 4, FIXED = 2, NWAVES = 3
        ! a padded field the frames are three quarters of along x and four fifths along y
        integer, parameter :: FIELD(2) = [512,400]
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
        call stack%patches%new(params, [2,2], real(LDIM-1,dp), [1.,1.])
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
        ! The same frames as the reduction of a larger field: a wave's frequency is its cycles over the field's
        ! length on each axis, whatever the size of the frames
        call bare_stack
        stack%ldim        = FIELD
        stack%ldim_padded = FIELD
        stack%smpd_work   = SMPD*real(FIELD)/real(LDIM)
        do iframe = 1,NF
            do k = 1,NWAVES
                u = real(CYCLES(1,k) + (iframe-FIXED)*GROWTH(1,k),dp)/real(FIELD(1),dp)
                v = real(CYCLES(2,k) + (iframe-FIXED)*GROWTH(2,k),dp)/real(FIELD(2),dp)
                q(k,iframe) = dose_weight(sqrt(u*u + v*v)/real(SMPD,dp), real(DOSE/real(NF),dp), iframe, NF)
            end do
        end do
        call stack%sum_shifted(intg, forctf)
        sum_intg = intg%get_rmat()
        err_intg = 0._dp
        do j = 1,LDIM(2),3
            do i = 1,LDIM(1),3
                e_intg = 0._dp
                do iframe = 1,NF
                    do k = 1,NWAVES
                        e_intg = e_intg + real(WEIGHTS(iframe),dp)*q(k,iframe)*wave(k, iframe, real(i,dp), real(j,dp))
                    end do
                end do
                err_intg = max(err_intg, abs(real(sum_intg(i,j,1),dp) - e_intg))
            end do
        end do
        call assert_true(err_intg <= SLACK, 'frames reduced from a field take the dose weights of its two lengths in Angstrom')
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
            stack%ldim        = LDIM
            stack%ldim_padded = LDIM
            stack%ldim_work   = LDIM
            stack%ldim_out    = LDIM
            stack%ldim_mic    = LDIM
            stack%smpd        = SMPD
            stack%smpd_scaled = SMPD
            stack%smpd_work   = SMPD
            stack%total_dose  = DOSE
            stack%kv          = 300.
            stack%ntransforms = 0
            stack%frameweights = WEIGHTS
            call spectra_of(vals, stack%spectra)
        end subroutine bare_stack

    end subroutine test_field_control

    ! A frame padded on both axes keeps its origin: a blob at a place of the native frame is found after the
    ! reduction at that place times the work size over the padded size, from the first sample, on each axis with
    ! its own ratio. The work spectrum cropped to the output size is the bytes of the reduction to that size
    subroutine test_origin_kept()
        real(dp), parameter   :: PLACE(2) = [301.3_dp, 57.6_dp], SIGMA = 4._dp
        integer,  parameter   :: REACH = 12
        complex,  allocatable :: spectra(:,:,:), cropped(:,:,:), direct(:,:,:)
        real,     allocatable :: vals(:,:,:), pixels(:,:,:), wide(:,:)
        type(planted_movie) :: movie
        type(image)         :: frames(1)
        complex(dp)         :: oracle
        real(dp)            :: centroid(2), expected(2), mass, fill, err, top
        integer             :: ldim(2), padded(2), grid(2), sums(2), mic(2), i, j, h, k, kphys
        write(*,'(A)') 'test_origin_kept'
        call movie%new
        ldim = movie%get_ldim()
        call movie%get_sizes(padded, grid, sums, mic)
        call movie%kill
        allocate(vals(ldim(1),ldim(2),1), spectra(grid(1)/2+1,grid(2),1), pixels(grid(1),grid(2),1), &
            &cropped(sums(1)/2+1,sums(2),1), direct(sums(1)/2+1,sums(2),1), wide(padded(1),padded(2)))
        do j = 1,ldim(2)
            do i = 1,ldim(1)
                vals(i,j,1) = real(exp(-((real(i,dp) - PLACE(1))**2 + (real(j,dp) - PLACE(2))**2)/(2._dp*SIGMA**2)))
            end do
        end do
        call frames(1)%new([ldim(1),ldim(2),1], 1., wthreads=.false.)
        call frames(1)%set_rmat(vals, .false.)
        call fft_crop_frames(frames, padded, spectra)
        call fft_crop_frames(frames, padded, direct)
        call crop_spectra(spectra, cropped)
        call ifft_stack(spectra, pixels)
        call frames(1)%kill
        call assert_true(all(padded > ldim) .and. all(grid > sums) .and. all(cropped == direct) .and. maxval(abs(direct)) > 0., &
            &'a spectrum of the work grid cropped to the output size is the one the reduction makes at that size')
        ! the components against their definition on the frame with its mean beyond its last sample on both axes
        fill = sum(real(vals,dp))/real(product(ldim),dp)
        wide = real(fill)
        wide(:ldim(1),:ldim(2)) = vals(:,:,1)
        err = 0._dp
        top = 0._dp
        do kphys = 1,grid(2),7
            k = kphys - 1 - merge(grid(2), 0, kphys - 1 >= grid(2)/2)
            do h = 0,grid(1)/2,11
                oracle = dft_component(wide, padded(1)/2+1, padded(2)/2+1, h, k)
                err    = max(err, abs(cmplx(spectra(h+1,kphys,1),kind=dp) - oracle))
                top    = max(top, abs(oracle))
            end do
        end do
        call assert_true(top > 0._dp .and. err <= 2.e-5_dp*top, 'a padded frame''s spectrum is that of the frame with its mean beyond its last sample')
        ! the blob's place, from its pixels within three widths of where it has to be
        expected = 1._dp + (PLACE - 1._dp)*real(grid,dp)/real(padded,dp)
        mass     = 0._dp
        centroid = 0._dp
        do j = nint(expected(2))-REACH,nint(expected(2))+REACH
            do i = nint(expected(1))-REACH,nint(expected(1))+REACH
                mass     = mass + real(pixels(i,j,1),dp)
                centroid = centroid + real([i,j],dp)*real(pixels(i,j,1),dp)
            end do
        end do
        centroid = centroid/mass
        call assert_real(0., real(maxval(abs(centroid - expected))), 0.01, &
            &'a place of the native frame is that place times the work size over the padded size after the reduction, from the first sample')
        call assert_real(1., real(mass/sum(real(vals,dp))*real(product(padded),dp)/real(product(grid),dp)), 1.e-3, &
            &'the reduction keeps the blob''s values')
        call assert_real(real(fill), real(sum(real(pixels,dp))/real(product(grid),dp)), 1.e-6, 'and a frame padded with its mean keeps its mean')
    end subroutine test_origin_kept

    ! The planted movie as production corrects it: padded on both axes, worked on its own grid, summed and trimmed.
    ! The model's values are the solver's times the padded size over the work size of their axis, a place by that
    ! ratio from the first sample; the row's are times the output over the work size. The sum is the scene at rest
    subroutine test_round_trip()
        integer,  parameter :: NPATCH(2) = [3,3], MARGIN = 8
        real(dp), parameter :: NOISE = 0.2_dp
        ! in the solver's pixels, where the patches' centres span the field
        real, parameter :: TOL_TRACK = 0.15
        ! a pixel, for a value that single precision carried through one product
        real,               parameter           :: EXACT = 1.e-5
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real(dp),           allocatable         :: polyn(:), patch_shifts(:,:,:,:), centers(:,:,:)
        integer,            allocatable         :: lims(:,:,:,:)
        real,               allocatable         :: vals(:,:,:), found_sum(:,:,:), scene_rest(:,:)
        type(planted_movie) :: movie
        type(image)         :: intg, forctf
        type(string)        :: fname, plot
        real(dp)            :: ratio(2), to_mic(2), extent(2), place(2), found(2), planted(2), stored(18,2), t, sxy, sxx, syy
        real                :: rmsd(2), rmsd_work(2), err, bid
        integer             :: ldim(2), padded(2), grid(2), sums(2), mic(2), nframes, iframe, axis, i, j
        write(*,'(A)') 'test_round_trip'
        allocate(params, stack)
        call movie%new
        ldim    = movie%get_ldim()
        call movie%get_sizes(padded, grid, sums, mic)
        nframes = movie%get_nframes()
        allocate(vals(ldim(1),ldim(2),nframes), scene_rest(mic(1),mic(2)))
        do iframe = 1,nframes
            call movie%frame(iframe, NOISE, .true., [1._dp,1._dp], vals(:,:,iframe))
        end do
        fname = 'tmp_movie_stack_round_trip.mrc'
        call write_movie(fname, vals)
        call fixture_params(params, movie%get_scale())
        call stack%new(params, fname, 1., 300.)
        call stack%align(-1.)
        call stack%shift_frames
        plot = 'tmp_movie_stack_round_trip_shifts.eps'
        call stack%align_patches(-1., NPATCH, plot, rmsd)
        call stack%sum_warped(intg, forctf)
        call del_file('tmp_movie_stack_round_trip_shifts.eps')
        call del_file('tmp_movie_stack_round_trip_shifts.pdf')
        call assert_true(all(stack%ldim == ldim) .and. all(stack%ldim_padded == padded) .and. all(stack%ldim_work == grid) .and. &
            &all(stack%ldim_out == sums) .and. all(stack%ldim_mic == mic) .and. all(padded > ldim) .and. all(mic < sums), &
            &'the movie is padded, summed at the even size nearest the padded one times the scale, worked on the efficient size above it, and trimmed')
        call assert_true(all(shape(stack%frames) == [grid(1),grid(2),nframes]) .and. all(intg%get_ldim() == [mic(1),mic(2),1]) .and. &
            &all(forctf%get_ldim() == [mic(1),mic(2),1]), 'the frames are on the work grid and both sums have the micrograph''s size')
        call assert_int(movie%get_fixed_frame(), stack%fixed_frame, 'the planted fixed frame is the central one')
        call assert_true(all(stack%model%ldim_padded == padded) .and. all(stack%model%ldim_work == grid) .and. &
            &all(stack%model%ldim_out == sums) .and. all(stack%model%ldim_mic == mic), 'the model holds the sizes of the correction')
        call assert_real(1./movie%get_scale(), stack%model%smpd, 1.e-6, 'and the micrograph''s nominal sampling, the native one over the scale')
        ! the hand-over: the padded size over the work size to the model, the output size over the work size to the row
        ratio     = real(padded,dp)/real(grid,dp)
        to_mic    = real(sums,dp)/real(grid,dp)
        extent    = real(ldim-1,dp)
        rmsd_work = stack%patches%get_polyfit_rmsd()
        call stack%patches%get_poly4star(polyn, patch_shifts, centers, lims)
        call assert_true(abs(ratio(1)/ratio(2) - 1._dp) > 0.005_dp .and. abs(to_mic(1)/to_mic(2) - 1._dp) > 0.005_dp .and. all(to_mic < 0.98_dp), &
            &'the two axes have ratios that differ by more than a half per cent, and the work grid is finer than the output''s')
        do axis = 1,2
            call assert_real(0., real(maxval(abs(merge(stack%model%drift_offsets_x, stack%model%drift_offsets_y, axis == 1) - &
                &ratio(axis)*stack%shifts(:,axis)))), EXACT, 'the model''s drift is the solver''s shifts times the ratio of their axis')
            call assert_real(0., real(maxval(abs(merge(stack%model%local_offsets_x, stack%model%local_offsets_y, axis == 1) - &
                &ratio(axis)*patch_shifts(axis,:,:,:)))), EXACT, 'and so are the patches'' offsets')
            call assert_real(0., real(maxval(abs(merge(stack%model%model_coeffs_x, stack%model%model_coeffs_y, axis == 1) - &
                &ratio(axis)*polyn(18*axis-17:18*axis)))), EXACT, 'and the polynomial''s coefficients, on the one basis')
            call assert_real(0., real(maxval(abs(stack%model%patch_coords(:,:,axis) - (1._dp + ratio(axis)*(centers(:,:,axis) - 1._dp))))), &
                &10.*EXACT, 'a patch''s centre is a place: the ratio times its distance from the first sample')
            call assert_real(0., real(maxval(abs(stack%model%patch_bounds(:,:,axis,:) - (1._dp + ratio(axis)*real(lims(:,:,axis,:)-1,dp))))), &
                &10.*EXACT, 'and so are its first and its last sample')
            call assert_true(minval(stack%model%patch_bounds(:,:,axis,1)) == 1. .and. maxval(stack%model%patch_bounds(:,:,axis,2)) <= real(ldim(axis)) .and. &
                &maxval(stack%model%patch_bounds(:,:,axis,2)) > real(ldim(axis)-2), 'the patches span the native field and none takes the padded margin')
            call assert_real(real(ratio(axis))*rmsd_work(axis), stack%model%rmsd_fit(axis), EXACT, &
                &'the model holds the fit''s residual in native pixels, converted once')
            call assert_real(real(to_mic(axis))*rmsd_work(axis), rmsd(axis), EXACT, &
                &'and the row takes it in the micrograph''s pixels, the solver''s times the output size over the work size')
        end do
        call assert_true(any(stack%model%patch_coords /= anint(stack%model%patch_coords)), 'the centres are no whole native pixels')
        call assert_true(all(rmsd < 0.5), 'the model fits the patches'' shifts closely')
        ! the patch statistic: each component in the micrograph's pixels, the output size over the padded, then combined
        bid = sqrt(real(sum((real(stack%model%local_offsets_x,dp)*to_mic(1)/ratio(1))**2 + &
            &(real(stack%model%local_offsets_y,dp)*to_mic(2)/ratio(2))**2))/real(size(stack%model%local_offsets_x)))
        call assert_real(bid, stack%get_patch_bid(), 1.e-4, 'the patch statistic is the RMS of the patches'' offsets in the micrograph''s pixels')
        ! The model by itself: its coefficients are the fit of its offsets at its centres over the native field,
        ! from the first frame; refitted at the fixed frame they leave the residual it holds
        stored(:,1) = stack%model%model_coeffs_x
        stored(:,2) = stack%model%model_coeffs_y
        rmsd        = stack%model%rmsd_fit
        call stack%model%refit_polynomial(1)
        call assert_real(0., real(max(maxval(abs(stack%model%model_coeffs_x - stored(:,1))), maxval(abs(stack%model%model_coeffs_y - stored(:,2))))), &
            &EXACT, 'the model''s coefficients are the fit of its own offsets and centres over the native field')
        call stack%model%refit_polynomial(stack%fixed_frame)
        call assert_real(0., maxval(abs(stack%model%rmsd_fit - rmsd)), 10.*EXACT, 'and the residual it holds is that fit''s at the fixed frame')
        err = 0.
        do iframe = 1,nframes
            t = real(iframe - stack%fixed_frame,dp)
            do j = 1,4
                do i = 1,5
                    ! From a fifth to four fifths of the field, which the patches' centres span: nearer the border
                    ! the model of 3 x 3 patches is an extrapolation, which this case does not judge
                    place    = 1._dp + (0.2_dp + 0.6_dp*real([i-1,j-1],dp)/[4._dp,3._dp])*extent
                    found(1) = real(stack%model%drift_offsets_x(iframe),dp) + &
                        &real(apply_patch_poly(stack%model%model_coeffs_x, pix2polycoords(place(1), extent(1)), pix2polycoords(place(2), extent(2)), t),dp)
                    found(2) = real(stack%model%drift_offsets_y(iframe),dp) + &
                        &real(apply_patch_poly(stack%model%model_coeffs_y, pix2polycoords(place(1), extent(1)), pix2polycoords(place(2), extent(2)), t),dp)
                    planted  = movie%drift(iframe) + movie%local(place(1), place(2), iframe)
                    err      = max(err, real(maxval(abs(found - planted)/ratio)))
                end do
            end do
        end do
        call assert_real(0., err, TOL_TRACK, 'the model''s drift and local motion together are the planted ones, in native pixels')
        ! the micrograph's pixels are the output's: the padded size over the output size in native pixels each
        call movie%rest(real(padded,dp)/real(sums,dp), scene_rest)
        found_sum = intg%get_rmat()
        sxy = sum(real(found_sum(1+MARGIN:mic(1)-MARGIN,1+MARGIN:mic(2)-MARGIN,1),dp)*&
            &real(scene_rest(1+MARGIN:mic(1)-MARGIN,1+MARGIN:mic(2)-MARGIN),dp))
        sxx = sum(real(found_sum(1+MARGIN:mic(1)-MARGIN,1+MARGIN:mic(2)-MARGIN,1),dp)**2)
        syy = sum(real(scene_rest(1+MARGIN:mic(1)-MARGIN,1+MARGIN:mic(2)-MARGIN),dp)**2)
        call assert_true(sxy/sqrt(sxx*syy) > 0.98_dp, 'the frames warped by the model sum to the scene at rest on the micrograph''s grid')
        call stack%kill
        call movie%kill
        call intg%kill
        call forctf%kill
        call del_file(fname)
    end subroutine test_round_trip

    ! Waves of whole cycles in six shells, up to 0.98 of the sum's Nyquist frequency, seen through a little local
    ! motion on the work grid and summed. A shell keeps the mean amplitude of its four waves in the sum. Two motions
    ! of one size give the measure twice: no shell may keep less than the reference by more than the two differ
    subroutine test_amplitude_by_shell()
        integer, parameter :: NF = 4, FIXED = 2, NSHELLS = 6, NDIRS = 4, NFIELDS = 2
        ! a field of 362 x 238 native pixels that is not padded, worked on at 270 x 180 and summed at 260 x 172
        integer, parameter :: FIELD(2) = [362,238], GRID(2) = [270,180], SUMS(2) = [260,172]
        ! a shell's radius over the Nyquist frequency of the sum, and a wave's direction in degrees
        real(dp), parameter :: RADII(NSHELLS) = [0.5_dp, 0.6_dp, 0.7_dp, 0.8_dp, 0.9_dp, 0.98_dp]
        real(dp), parameter :: ANGLES(NDIRS)  = [10._dp, 35._dp, 55._dp, 80._dp]
        ! a motion in the sum's pixels a frame, along x and along y: its terms 1, x and y, with x and y from -0.5 to 0.5
        real(dp), parameter :: MOTION(3,2,NFIELDS) = reshape([0.05_dp, 0.20_dp, -0.15_dp, -0.04_dp, -0.18_dp, 0.22_dp, &
            &-0.05_dp, -0.15_dp, 0.20_dp, 0.04_dp, 0.22_dp, -0.18_dp], [3,2,NFIELDS])
        ! What sums of frames held and warped on the sum's own grid, by bilinear interpolation, keep of a shell under
        ! each motion, and the largest difference of the two in a shell: the reference a sum made otherwise is held to
        real,               parameter           :: KEPT_REF(NSHELLS,NFIELDS) = reshape([0.93323, 0.90672, 0.88217, 0.85642, 0.83290, 0.81447, &
            &0.93323, 0.90611, 0.88156, 0.85555, 0.83216, 0.81329], [NSHELLS,NFIELDS])
        real,               parameter           :: TOL_KEPT = 0.0012
        class(parameters),  allocatable, target :: params
        class(movie_stack), allocatable         :: stack
        real,               allocatable         :: found_sum(:,:,:)
        type(image) :: intg, forctf
        complex(dp) :: comp
        real(dp)    :: coeffs(18,2), phase(NDIRS,NSHELLS), place(2), point(2), moved(2), extent(2), finer(2), u, v, t, arg
        real        :: kept(NSHELLS,NFIELDS)
        integer     :: cycles(2,NDIRS,NSHELLS)
        integer     :: ifield, iframe, ishell, idir, i, j, round
        write(*,'(A)') 'test_amplitude_by_shell'
        allocate(params, stack)
        call fixture_params(params, 1.)
        ! the work grid's pixels in a pixel of the sum, and the native field's extent in work pixels
        finer  = real(GRID,dp)/real(SUMS,dp)
        extent = real(FIELD-1,dp)*real(GRID,dp)/real(FIELD,dp)
        do ishell = 1,NSHELLS
            do idir = 1,NDIRS
                cycles(:,idir,ishell) = nint(RADII(ishell)*[cos(ANGLES(idir)*PI_DP/180._dp), sin(ANGLES(idir)*PI_DP/180._dp)]*real(SUMS/2,dp))
                phase(idir,ishell)    = 0.7_dp*real(idir + NDIRS*(ishell-1),dp)
            end do
        end do
        do ifield = 1,NFIELDS
            ! the terms t, x*t and y*t of the model, in work pixels
            coeffs = 0._dp
            coeffs([1,4,10],1) = MOTION(:,1,ifield)*finer(1)
            coeffs([1,4,10],2) = MOTION(:,2,ifield)*finer(2)
            call stack%kill
            stack%p_ptr       => params
            stack%nframes     = NF
            stack%ldim        = FIELD
            stack%ldim_padded = FIELD
            stack%ldim_work   = GRID
            stack%ldim_out    = SUMS
            stack%ldim_mic    = SUMS
            stack%smpd        = 1.
            stack%smpd_scaled = 1.
            stack%smpd_work   = 1.
            stack%ntransforms = 0
            allocate(stack%frameweights(NF), source=1./real(NF))
            allocate(stack%frames(GRID(1),GRID(2),NF), stack%patches)
            ! The sum reads a frame at a place less the motion there, so a frame shows at a place the scene's
            ! point that solves point = place + motion(point): three rounds of the fixed point, on the work grid
            do iframe = 1,NF
                t = real(iframe - FIXED,dp)
                do j = 1,GRID(2)
                    do i = 1,GRID(1)
                        place = real([i,j],dp)
                        point = place
                        do round = 1,3
                            u     = (point(1) - 1._dp)/extent(1) - 0.5_dp
                            v     = (point(2) - 1._dp)/extent(2) - 0.5_dp
                            moved = [planted_field(coeffs(:,1), u, v, t), planted_field(coeffs(:,2), u, v, t)]
                            point = place + moved
                        end do
                        stack%frames(i,j,iframe) = real(scene(1._dp + (point - 1._dp)/finer))
                    end do
                end do
            end do
            call stack%patches%new(params, [2,2], extent, real(real(GRID,dp)/real(FIELD,dp)))
            call stack%patches%set_fixed_frame(FIXED)
            call stack%patches%set_interp_fixed_frame(FIXED)
            call stack%patches%set_poly_coeffs(coeffs)
            call stack%sum_warped(intg, forctf)
            found_sum = intg%get_rmat()
            do ishell = 1,NSHELLS
                kept(ishell,ifield) = 0.
                do idir = 1,NDIRS
                    comp = cmplx(0._dp, 0._dp, dp)
                    do j = 1,SUMS(2)
                        do i = 1,SUMS(1)
                            arg  = wave_phase(idir, ishell, real([i,j],dp))
                            comp = comp + real(found_sum(i,j,1),dp)*cmplx(cos(arg), -sin(arg), dp)
                        end do
                    end do
                    kept(ishell,ifield) = kept(ishell,ifield) + real(2._dp*abs(comp)/real(product(SUMS),dp))/real(NDIRS)
                end do
            end do
        end do
        call assert_true(all(kept(1,:) > kept(NSHELLS,:)) .and. all(kept <= 1. + 1.e-4), &
            &'a sum of frames read between their pixels keeps less of a fine wave than of a coarse one, and never more than all')
        call assert_real(0., max(0., maxval(KEPT_REF - kept)), TOL_KEPT, 'no shell keeps less in the sum than the reference by more than its two motions differ')
        call stack%kill
        call intg%kill
        call forctf%kill

      contains

        ! the phase of a wave at a place in the sum's pixels: whole cycles over the sum, counted from the first sample
        pure function wave_phase( idir, ishell, at ) result( arg )
            integer,  intent(in) :: idir, ishell
            real(dp), intent(in) :: at(2)
            real(dp) :: arg
            arg = 2._dp*PI_DP*sum(real(cycles(:,idir,ishell),dp)*(at - 1._dp)/real(SUMS,dp)) + phase(idir,ishell)
        end function wave_phase

        ! the scene at a place: waves of unit amplitude
        pure function scene( at ) result( val )
            real(dp), intent(in) :: at(2)
            real(dp) :: val
            integer  :: is, id
            val = 0._dp
            do is = 1,NSHELLS
                do id = 1,NDIRS
                    val = val + cos(wave_phase(id, is, at))
                end do
            end do
        end function scene

    end subroutine test_amplitude_by_shell

end submodule simple_movie_stack_tester
