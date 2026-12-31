!@descr: unit tests for the alignment of a movie's patches and frames in batches (simple_motion_align_batch)
! The kernels on rows are held against double-precision oracles that share no transform, gather or table with
! them; the aligner against movies of a scene in closed form whose displacements are planted.
submodule (simple_motion_align_batch) simple_motion_align_batch_tester
!$ use omp_lib,                  only: omp_get_max_threads, omp_set_num_threads
use simple_type_defs,            only: CORRW_CRIT, UNIFORM_CRIT
use simple_image,                only: image
use simple_rnd,                  only: rnd_scope_key, RND_PROG_MOTION, RND_PASS_GLOBAL, RND_PASS_PATCH, RND_PASS_RETRY
use simple_test_motion_fixture,  only: motion_scene, dft_component, spectra_of
use simple_motion_correct_utils, only: motion_align_weights
use simple_test_utils,           only: assert_true, assert_int
implicit none

real(dp),       parameter :: TWOPI_DP = 6.283185307179586476925286766559_dp
integer(int64), parameter :: SEED     = 20261229_int64
! the scene: waves between these frequencies (cycles a pixel) lie in the band of the fixtures' resolution limits
integer,        parameter :: NWAVES   = 32
real(dp),       parameter :: FMIN = 0.03_dp, FMAX = 0.17_dp
! Truth tolerances in pixels: a fixture's planted values are recovered to within the error measured on it with
! the solver of one frame at a time, from three seeds of its start shifts, plus this margin
real,           parameter :: TRUTH_MARGIN = 0.02
real,           parameter :: ERR_TRACKS(4) = [6.2759e-2, 4.3276e-2, 6.1497e-2, 2.4097e-1], ERR_ZERO = 2.9638e-4, ERR_REST = 2.0645e-2
real,           parameter :: ERR_FAR(3) = [4.7994e-2, 3.3953e-1, 3.0117]

contains

    module subroutine run_all_motion_align_batch_tests()
        write(*,'(A)') '**** running all batch alignment tests ****'
        call test_rows_against_dft()
        call test_shift_sign()
        call test_shift_terms()
        call test_leave_one_out()
        call test_map_peak()
        call test_row_weights()
        call test_frame_scale()
        call test_solve_begun_again()
        call test_planted_tracks([160,94], 0.5, ERR_TRACKS(1))
        call test_planted_tracks([94,160], 0.5, ERR_TRACKS(2))
        call test_planted_tracks([96,96],  0.5, ERR_TRACKS(3))
        call test_planted_tracks([96,96],  3.,  ERR_TRACKS(4))
        call test_zero_motion()
        call test_frame_at_rest()
        call test_far_starts(0.5, ERR_FAR(1))
        call test_far_starts(3.,  ERR_FAR(2))
        call test_far_starts(12., ERR_FAR(3))
        call test_undefined_energies()
        call test_start_shift_draws()
        call test_batch_sizes()
    end subroutine run_all_motion_align_batch_tests

    ! FIXTURES

    subroutine fixture_params( params, trs, wcrit )
        class(parameters), intent(inout) :: params
        real,              intent(in)    :: trs
        integer,           intent(in)    :: wcrit
        params%hp           = 60.
        params%lpstart      = 8.
        params%lpstop       = 5.3
        params%trs          = trs
        params%scale_movies = 1.
        params%wcrit_enum   = wcrit
    end subroutine fixture_params

    ! the pixels of frames of a scene that drifts as one: frame i shows the scene at x + drift(i,:)
    subroutine drifting_scene( scene_seed, drift, noise, vals )
        integer, intent(in)  :: scene_seed
        real,    intent(in)  :: drift(:,:), noise
        real,    intent(out) :: vals(:,:,:)
        type(motion_scene) :: scene
        real(dp)           :: dx(size(vals,1),size(vals,2)), dy(size(vals,1),size(vals,2))
        integer            :: i
        call scene%new(NWAVES, FMIN, FMAX, scene_seed)
        do i = 1,size(vals,3)
            dx = real(drift(i,1),dp)
            dy = real(drift(i,2),dp)
            call scene%frame(dx, dy, real(noise,dp), vals(:,:,i))
        end do
        call scene%kill
    end subroutine drifting_scene

    ! KERNELS

    ! The rows of both sources are the Fourier components of the pixels by definition: windows cut from frames
    ! in real space (a patch off the frame's corner, a non-square box, negative k) and whole frames given as spectra
    subroutine test_rows_against_dft()
        integer,                   parameter   :: LDIM(2) = [112,90], LDIM_PATCH(2) = [64,48], CORNERS(2,2) = reshape([1,1,41,37], [2,2])
        integer,                   parameter   :: NF = 2, STRIDE = 37
        real,                      parameter   :: REL_TOL = 2.e-5
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: spectra(:,:,:)
        complex(dp) :: oracle
        real(dp)    :: err, scale
        real        :: vals(LDIM(1),LDIM(2),NF), drift(NF,2)
        integer     :: i, iframe, ib, x0, y0
        write(*,'(A)') 'test_rows_against_dft'
        allocate(params, aligner)
        call fixture_params(params, 8., CORRW_CRIT)
        drift = 0.
        call drifting_scene(11, drift, 0.5, vals)
        call aligner%new(params, LDIM_PATCH, [1.,1.], [1.,1.], NF, CORNERS, 60., 0., 1, .false.)
        call aligner%alloc_batch(.false.)
        call aligner%gather_windows(vals, 1, 2)
        call aligner%fill_rows(aligner%disc, 2)
        err   = 0._dp
        scale = 0._dp
        do ib = 1,2
            x0 = CORNERS(1,ib) - 1
            y0 = CORNERS(2,ib) - 1
            do iframe = 1,NF
                do i = 1,aligner%disc%ncomp,STRIDE
                    oracle = dft_component(vals(x0+1:x0+LDIM_PATCH(1),y0+1:y0+LDIM_PATCH(2),iframe), LDIM_PATCH(1)/2+1, &
                        &LDIM_PATCH(2)/2+1, aligner%disc%hk(1,i), aligner%disc%hk(2,i))
                    err    = max(err, abs(cmplx(aligner%rows(i,iframe,ib),kind=dp) - oracle))
                    scale  = max(scale, abs(oracle))
                end do
            end do
        end do
        call assert_true(aligner%disc%nh0 > 0 .and. minval(aligner%disc%hk(2,:)) < 0 .and. scale > 0._dp, &
            &'the discrete band holds the line h = 0 and negative k, and the windows hold signal')
        call assert_true(err <= REL_TOL*scale, 'a window''s rows are its Fourier components, the origin at its centre pixel')
        call aligner%kill
        ! whole frames, handed over as spectra: the continuous band, without a b-factor
        call spectra_of(vals, spectra)
        call aligner%new(params, LDIM, [1.,1.], [1.,1.], NF, reshape([1,1], [2,1]), 60., 0., 1, .false.)
        call aligner%alloc_batch(.true.)
        call aligner%fill_rows(aligner%cont, 1, spectra, aligner%wcont)
        err   = 0._dp
        scale = 0._dp
        do iframe = 1,NF
            do i = 1,aligner%cont%ncomp,5*STRIDE
                oracle = dft_component(vals(:,:,iframe), LDIM(1)/2+1, LDIM(2)/2+1, aligner%cont%hk(1,i), aligner%cont%hk(2,i))
                err    = max(err, abs(cmplx(aligner%rows(i,iframe,1),kind=dp) - oracle))
                scale  = max(scale, abs(oracle))
            end do
        end do
        call assert_true(all(aligner%wcont == 1.), 'without a b-factor the continuous rows are not weighted')
        call assert_true(err <= REL_TOL*scale, 'a whole frame''s rows are the components of its spectrum')
        call aligner%kill
    end subroutine test_rows_against_dft

    ! A row shifted by s is the row of the pixels read s further on: out(x) = in(x + s), the content moves by -s.
    ! The pixels are rolled around the box by whole pixels, which is exact
    subroutine test_shift_sign()
        integer,                   parameter   :: LDIM(2) = [64,48], ROLL(2) = [3,-2]
        real,                      parameter   :: REL_TOL = 2.e-5
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: shifted(:)
        real    :: vals(LDIM(1),LDIM(2),2), drift(1,2), shconst(2)
        integer :: n
        write(*,'(A)') 'test_shift_sign'
        allocate(params, aligner)
        call fixture_params(params, 8., CORRW_CRIT)
        drift = 0.
        call drifting_scene(12, drift, 0.5, vals(:,:,1:1))
        vals(:,:,2) = cshift(cshift(vals(:,:,1), ROLL(1), 1), ROLL(2), 2)
        call aligner%new(params, LDIM, [1.,1.], [1.,1.], 2, reshape([1,1], [2,1]), 60., 0., 1, .false.)
        call aligner%alloc_batch(.false.)
        call aligner%gather_windows(vals, 1, 1)
        call aligner%fill_rows(aligner%cont, 1)
        n       = aligner%cont%ncomp
        shconst = real(TWOPI_DP)/real(LDIM)
        allocate(shifted(n))
        call shift_row(aligner%cont%nh0, aligner%cont%hk, aligner%cont%runs, aligner%cont%hmax, aligner%cont%kmax, &
            &shconst, real(ROLL), aligner%rows(:n,1,1), shifted)
        call assert_true(maxval(abs(shifted - aligner%rows(:n,2,1))) <= REL_TOL*maxval(abs(shifted)), &
            &'a row shifted by s is the row of the pixels s further on')
        call assert_true(maxval(abs(aligner%rows(:n,1,1) - aligner%rows(:n,2,1))) > 0.1*maxval(abs(shifted)), &
            &'and the roll did move the pixels')
        call aligner%kill
    end subroutine test_shift_sign

    ! The sums of row_shift_terms against the correlation written out from its definition, and its derivatives
    ! by differences; the bounding curvature against the Hessian; the energies against their definition
    subroutine test_shift_terms()
        integer,  parameter :: HMAX = 6, KMAX = 5
        real,     parameter :: FW = 0.3, SHCONST(2) = [0.19, 0.27]
        real(dp), parameter :: V(2) = [0.37_dp, -0.21_dp], STEP = 1.e-3_dp
        type(band_list) :: band
        integer, allocatable :: hk(:,:)
        complex, allocatable :: ref(:), row(:)
        logical, allocatable :: keep(:)
        real(dp) :: s(6), c(3), grad(2), hess(3), e_row, e_ref, o_row, o_ref, w
        integer  :: i
        write(*,'(A)') 'test_shift_terms'
        call all_components(HMAX, KMAX, hk)
        allocate(keep(size(hk,2)))
        ! a ragged band: lines of k with a gap in h
        keep = mod(hk(1,:)*3 + hk(2,:)*5, 7) /= 0
        call make_band(hk, keep, band)
        allocate(ref(band%ncomp), row(band%ncomp))
        do i = 1,band%ncomp
            row(i) = cmplx(sin(0.7*real(i)) + 0.2, cos(1.3*real(i)))
            ref(i) = cmplx(cos(0.4*real(i)), sin(0.9*real(i)) - 0.1)
        end do
        call row_shift_terms(band%nh0, band%hk, band%runs, band%hmax, band%kmax, SHCONST, FW, ref, row, V, s)
        call assert_true(abs(s(1) - corr_sum(V)) <= 1.e-12_dp*abs(s(1)), 'the first sum is the correlation''s numerator')
        grad    = [(corr_sum(V + [STEP,0._dp]) - corr_sum(V - [STEP,0._dp])), &
            &(corr_sum(V + [0._dp,STEP]) - corr_sum(V - [0._dp,STEP]))] / (2._dp*STEP)
        hess(1) = (corr_sum(V + [STEP,0._dp]) - 2._dp*corr_sum(V) + corr_sum(V - [STEP,0._dp])) / STEP**2
        hess(3) = (corr_sum(V + [0._dp,STEP]) - 2._dp*corr_sum(V) + corr_sum(V - [0._dp,STEP])) / STEP**2
        hess(2) = (corr_sum(V + [STEP,STEP]) - corr_sum(V + [STEP,-STEP]) - corr_sum(V + [-STEP,STEP]) + &
            &corr_sum(V - [STEP,STEP])) / (4._dp*STEP**2)
        call assert_true(maxval(abs(s(2:3) + grad)) <= 1.e-6_dp*maxval(abs(grad)), &
            &'the next two are minus the numerator''s gradient: the gradient of the cost')
        call assert_true(maxval(abs(s(4:6) + hess)) <= 1.e-5_dp*maxval(abs(hess)), &
            &'the last three are minus its second derivatives: the Hessian of the cost')
        call row_major_curv(band%nh0, band%hk, band%runs, SHCONST, FW, ref, row, c)
        call assert_true(c(1) - s(4) >= 0._dp .and. (c(1)-s(4))*(c(3)-s(6)) - (c(2)-s(5))**2 >= -1.e-12_dp*c(1)*c(3), &
            &'the bounding curvature less the Hessian is positive semi-definite')
        call row_energies(band%nh0, FW, ref, row, e_row, e_ref)
        o_row = 0._dp
        o_ref = 0._dp
        do i = 1,band%ncomp
            w     = merge(1._dp, 2._dp, band%hk(1,i) == 0)
            o_row = o_row + w*abs(cmplx(row(i),kind=dp))**2
            o_ref = o_ref + w*abs(cmplx(ref(i),kind=dp) - real(FW,dp)*cmplx(row(i),kind=dp))**2
        end do
        call assert_true(abs(e_row - o_row) <= 1.e-12_dp*o_row .and. abs(e_ref - o_ref) <= 1.e-12_dp*o_ref, &
            &'the energies count h = 0 once and the other components twice')
        ! a reference that is the row scaled: every product is real and positive, the correlation at rest is one
        ref = (FW + 2.)*row
        call row_shift_terms(band%nh0, band%hk, band%runs, band%hmax, band%kmax, SHCONST, FW, ref, row, [0._dp,0._dp], s)
        call row_major_curv(band%nh0, band%hk, band%runs, SHCONST, FW, ref, row, c)
        call row_energies(band%nh0, FW, ref, row, e_row, e_ref)
        call assert_true(maxval(abs(c - s(4:6))) <= 1.e-12_dp*maxval(abs(c)), &
            &'where the row is its reference the bound is the Hessian')
        ! the reference is a multiple of the row to the rounding of its single precision
        call assert_true(abs(s(1)/sqrt(e_row*e_ref) - 1._dp) <= 1.e-6_dp .and. maxval(abs(s(2:3))) <= 1.e-6_dp*abs(s(1)), &
            &'and the correlation is one with no gradient')
      contains

        ! the numerator of the correlation at one more shift of v, from its definition
        real(dp) function corr_sum( v )
            real(dp), intent(in) :: v(2)
            complex(dp) :: t
            real(dp)    :: arg
            integer     :: j
            corr_sum = 0._dp
            do j = 1,band%ncomp
                t        = (cmplx(ref(j),kind=dp) - real(FW,dp)*cmplx(row(j),kind=dp)) * conjg(cmplx(row(j),kind=dp))
                arg      = real(band%hk(1,j),dp)*real(SHCONST(1),dp)*v(1) + real(band%hk(2,j),dp)*real(SHCONST(2),dp)*v(2)
                corr_sum = corr_sum + merge(1._dp, 2._dp, band%hk(1,j) == 0)*real(t*cmplx(cos(arg), sin(arg), dp),dp)
            end do
        end function corr_sum

    end subroutine test_shift_terms

    ! A frame's reference is the weighted sum of the other frames, taken out of the patch's sum with the weight
    ! the sum was made with, whatever the frames' weights have become since. Both stages normalise with the
    ! energy of that reference and the continuous stage scores against it: here against the sum of the other
    ! frames formed in double from the shifted rows
    subroutine test_leave_one_out()
        integer,                   parameter   :: LDIM(2) = [64,48], NF = 5
        real,                      parameter   :: WEIGHTS(NF) = [0.1, 0.3, 0.15, 0.25, 0.2], LATER(NF) = [0.3, 0.1, 0.25, 0.15, 0.2], REL_TOL = 1.e-4
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex(dp),               allocatable :: loo(:), row(:)
        real(dp) :: denom, f, g(2), curv(2,2), o_loo, o_row, o_cross, o_all, wk
        real     :: vals(LDIM(1),LDIM(2),NF), drift(NF,2), norm
        integer  :: i, iframe, jframe, n, stage
        logical  :: done(1), valid
        write(*,'(A)') 'test_leave_one_out'
        allocate(params, aligner)
        call fixture_params(params, 8., CORRW_CRIT)
        drift(:,1) = [(0.2*real(i), i=1,NF)]
        drift(:,2) = [(-0.1*real(i), i=1,NF)]
        call drifting_scene(13, drift, 1., vals)
        call aligner%new(params, LDIM, [1.,1.], [1.,1.], NF, reshape([1,1], [2,1]), 60., 0., 1, .false.)
        call aligner%alloc_batch(.false.)
        call aligner%gather_windows(vals, 1, 1)
        aligner%shifts = 0.
        done           = .false.
        do stage = 1,2
            aligner%frameweights(:,1) = WEIGHTS
            if( stage == 1 )then
                call aligner%fill_rows(aligner%disc, 1)
                n = aligner%disc%ncomp
                call aligner%shift_rows(aligner%disc, [0.1,0.1], 1, 1, done)
            else
                call aligner%fill_rows(aligner%cont, 1, w=aligner%wcont)
                n = aligner%cont%ncomp
                call aligner%shift_rows(aligner%cont, [0.1,0.1], 1, 1, done)
            endif
            call aligner%sum_refs(n, 1, 1, done)
            aligner%frameweights(:,1) = LATER
            allocate(loo(n), row(n))
            do iframe = 1,NF
                row = cmplx(aligner%rows_sh(:n,iframe,1),kind=dp)
                loo = cmplx(0._dp, 0._dp, dp)
                do jframe = 1,NF
                    if( jframe /= iframe ) loo = loo + real(WEIGHTS(jframe),dp)*cmplx(aligner%rows_sh(:n,jframe,1),kind=dp)
                end do
                o_loo   = 0._dp
                o_row   = 0._dp
                o_cross = 0._dp
                o_all   = 0._dp
                do i = 1,n
                    if( stage == 1 )then
                        wk = real(aligner%wdisc(i,LP_STOP),dp)*merge(1._dp, 2._dp, aligner%disc%hk(1,i) == 0)
                    else
                        wk = merge(1._dp, 2._dp, aligner%cont%hk(1,i) == 0)
                    endif
                    o_loo   = o_loo   + wk*abs(loo(i))**2
                    o_row   = o_row   + wk*abs(row(i))**2
                    o_cross = o_cross + wk*real(loo(i)*conjg(row(i)),dp)
                    o_all   = o_all   + wk*abs(loo(i) + real(WEIGHTS(iframe),dp)*row(i))**2
                end do
                if( stage == 1 )then
                    call aligner%map_spectrum(1, iframe, LP_STOP, norm, valid)
                    denom = real(norm,dp)
                else
                    call aligner%row_norm(1, iframe, denom, valid)
                    call aligner%solver_terms([0.1,0.1], 1, iframe, denom, [0._dp,0._dp], f, g, curv)
                    call assert_true(abs(-f*denom - o_cross) <= REL_TOL*sqrt(o_loo*o_row), &
                        &'a frame is scored against the weighted sum of the other frames')
                endif
                call assert_true(valid .and. abs(denom**2 - o_loo*o_row) <= REL_TOL*o_loo*o_row, &
                    &'a frame''s reference is the sum of the other frames with the weights the sum was made with')
                call assert_true(abs(denom**2 - o_all*o_row) > 100.*REL_TOL*o_all*o_row, 'and not the sum of all frames')
            end do
            deallocate(loo, row)
        end do
        call aligner%kill
    end subroutine test_leave_one_out

    ! The peak of a map that is a paraboloid about a planted point is found there, the origin being the first
    ! pixel and the indices wrapping; a window too small to hold it ends on its edge without a move outwards
    subroutine test_map_peak()
        integer,  parameter :: NX = 16, NY = 12
        real(dp), parameter :: TOP(2) = [-2.3_dp, 1.4_dp]
        real(dp) :: dshift(2), ox, oy
        real     :: rmap(NX,NY), peak
        integer  :: i, j
        write(*,'(A)') 'test_map_peak'
        do j = 1,NY
            do i = 1,NX
                ox        = real(modulo(i-1+NX/2, NX) - NX/2,dp)
                oy        = real(modulo(j-1+NY/2, NY) - NY/2,dp)
                rmap(i,j) = real(10._dp - (ox - TOP(1))**2 - 0.5_dp*(oy - TOP(2))**2)
            end do
        end do
        call map_peak(rmap, [4,4], peak, dshift)
        call assert_true(maxval(abs(dshift - TOP)) < 1.e-5_dp, 'the top of a paraboloid is found between the pixels, left of and above the origin')
        call assert_true(abs(peak - (10. - 0.09 - 0.5*0.16)) < 1.e-5, 'the score is the map''s value at the nearest pixel')
        call map_peak(rmap, [1,4], peak, dshift)
        call assert_true(dshift(1) == -1._dp .and. abs(dshift(2) - TOP(2)) < 1.e-5_dp, &
            &'a peak on the window''s edge is not moved along the axis on which its neighbour is higher')
    end subroutine test_map_peak

    ! The discrete stage's weights: one in the flat of the band, the squared b-factor envelope with a b-factor,
    ! zero outside the band and at its two limits, between zero and one on the raised-cosine edges, and the
    ! same numbers on an image's grid as on a list of components
    subroutine test_row_weights()
        integer, parameter :: LDIM(2) = [128,96], HK(2,7) = reshape([0,1, 2,0, 5,0, 10,-10, 0,24, 20,10, 0,30], [2,7])
        real,    parameter :: SMPD = 1., HP = 48., LP = 4., BFAC = 50., SIDES(2) = [140.,90.]
        type(image) :: grid
        real, allocatable :: on_grid(:,:)
        real    :: w(7), wb(7), s2
        integer :: i, phys(3)
        write(*,'(A)') 'test_row_weights'
        ! the limits are Fourier indices of the shorter side: 96/48 = 2 and 96/4 = 24, the edges three indices wide
        call motion_align_row_weights(LDIM, SMPD, real(LDIM)*SMPD, HP, LP, 0., 47, HK, w)
        call assert_true(w(1) == 0. .and. w(2) == 0. .and. abs(w(5)) < 1.e-10 .and. w(7) == 0., &
            &'no weight below the high-pass limit, at either limit, or beyond the low-pass limit')
        call assert_true(w(3) == 1. .and. abs(w(4) - 1.) < 1.e-6, 'a weight of one in the flat of the band')
        call assert_true(w(6) > 0. .and. w(6) < 1. .and. abs(w(6) - (0.5*(1.+cos(acos(-1.)*(sqrt(500.)-21.)/3.)))**2) < 1.e-5, &
            &'a raised cosine, squared, on the low-pass edge')
        call motion_align_row_weights(LDIM, SMPD, real(LDIM)*SMPD, HP, LP, BFAC, 47, HK, wb)
        s2 = (10./128.)**2 + (10./96.)**2
        call assert_true(abs(wb(4) - exp(-s2*BFAC/4.)**2) < 1.e-6 .and. all(wb <= w), &
            &'times the squared envelope of the b-factor at the component''s spatial frequency')
        ! pixels that are not square: a frequency is an index over the side of its axis, and the band does not move
        call motion_align_row_weights(LDIM, SMPD, SIDES, HP, LP, BFAC, 47, HK, wb)
        s2 = (10./SIDES(1))**2 + (10./SIDES(2))**2
        call assert_true(abs(wb(4) - exp(-s2*BFAC/4.)**2) < 1.e-6 .and. abs(wb(3) - exp(-(5./SIDES(1))**2*BFAC/4.)**2) < 1.e-6 .and. &
            &all((wb > 0.) .eqv. (w > 0.)), 'with the two sides of the field in Angstrom, each axis has its own frequency')
        call motion_align_row_weights(LDIM, SMPD, real(LDIM)*SMPD, HP, LP, BFAC, 47, HK, wb)
        call grid%new([LDIM(1),LDIM(2),1], SMPD, wthreads=.false.)
        call grid%zero_and_flag_ft
        phys = grid%get_array_shape()
        allocate(on_grid(phys(1),phys(2)))
        call motion_align_weights(grid, [LDIM(1),LDIM(2),1], SMPD, HP, LP, BFAC, on_grid)
        do i = 1,size(HK,2)
            phys = grid%comp_addr_phys(HK(1,i), HK(2,i), 0)
            call assert_true(on_grid(phys(1),phys(2)) == wb(i), 'the weights on an image''s grid are those of the list')
        end do
        call grid%kill
    end subroutine test_row_weights

    ! Frames of 96 x 80 pixels of 1.25 and 1.6 A are 120 and 128 A long: a component of the continuous stage is
    ! weighted at its frequency on those lengths. A search of 8 pixels of a movie whose pixel is 0.75 and 0.5 of
    ! the frames' is 6 and 4 of theirs wide, and a continuous solve 3.75 and 2.5
    subroutine test_frame_scale()
        integer,                   parameter   :: LDIM(2) = [96,80], NF = 4
        real,                      parameter   :: SAMPLING(2) = [1.25,1.6], PIXEL(2) = [0.75,0.5], BFAC = 60.
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        real(dp) :: expected, worst
        integer  :: i, nskew
        write(*,'(A)') 'test_frame_scale'
        allocate(params, aligner)
        call fixture_params(params, 8., UNIFORM_CRIT)
        call aligner%new(params, LDIM, SAMPLING, PIXEL, NF, reshape([1,1], [2,1]), 60., BFAC, 2, .false.)
        worst = 0._dp
        nskew = 0
        do i = 1,aligner%cont%ncomp
            expected = exp(-(real(aligner%cont%hk(1,i),dp)/120._dp)**2*real(BFAC,dp)/4._dp) * &
                &exp(-(real(aligner%cont%hk(2,i),dp)/128._dp)**2*real(BFAC,dp)/4._dp)
            worst    = max(worst, abs(real(aligner%wcont(i),dp) - expected))
            if( abs(aligner%cont%hk(2,i)) >= 8 ) nskew = nskew + 1
        end do
        call assert_true(nskew > 100 .and. worst < 1.e-6_dp, 'a b-factor weight at the frequency on the two lengths of the frames')
        call assert_true(all(aligner%trs == [6.,4.]), 'the search''s half-width in pixels of the frames, an axis')
        call aligner%alloc_batch(.true.)
        call assert_true(all(aligner%box(1)%upper == [3.75_dp,2.5_dp]) .and. all(aligner%box(1)%lower == [-3.75_dp,-2.5_dp]), &
            &'and a continuous solve''s')
        call aligner%kill
    end subroutine test_frame_scale

    ! A row's solve is begun again at every outer iteration: a state that has finished one solve and begins
    ! another gives the points, the cost and the counts of a fresh state
    subroutine test_solve_begun_again()
        real(dp), parameter :: FIRST(2) = [0.8_dp, -0.3_dp], SECOND(2) = [-0.5_dp, 0.6_dp]
        type(lm_state)       :: used, fresh
        type(lm_box_problem) :: box_used, box_fresh
        type(lm_options)     :: opts
        write(*,'(A)') 'test_solve_begun_again'
        opts%maxits = 12
        allocate(opts%scale(2), source=1._dp)
        allocate(opts%active(2), source=.true.)
        call solve(used, box_used, FIRST)
        call assert_true(used%outcome%converged .and. maxval(abs(box_used%x - FIRST)) < 1.e-4_dp, 'the solve finds the minimum')
        call solve(used, box_used, SECOND)
        call solve(fresh, box_fresh, SECOND)
        call assert_true(all(box_used%x == box_fresh%x) .and. used%outcome%f == fresh%outcome%f .and. &
            &used%outcome%niter == fresh%outcome%niter .and. used%outcome%ntrials == fresh%outcome%ntrials .and. &
            &used%outcome%naccepted == fresh%outcome%naccepted .and. (used%outcome%converged .eqv. fresh%outcome%converged), &
            &'a state begun again solves as a fresh one does')
      contains

        ! from the origin, the minimum of a quartic bowl about centre, within a box of one about the origin
        subroutine solve( state, box, centre )
            type(lm_state),       intent(inout) :: state
            type(lm_box_problem), intent(inout) :: box
            real(dp),             intent(in)    :: centre(2)
            real(dp) :: f, g(2), curv(2,2)
            box%bounded = .true.
            box%lower   = [-1._dp, -1._dp]
            box%upper   = [ 1._dp,  1._dp]
            box%x       = [ 0._dp,  0._dp]
            box%trial   = box%x
            call terms(box%trial, centre, f, g, curv)
            call state%begin(opts, f, g, curv)
            do while( state%advance(box) == LM_TRIAL )
                call terms(box%trial, centre, f, g, curv)
                call state%supply(box, f, g, curv)
            end do
        end subroutine solve

        pure subroutine terms( x, centre, f, g, curv )
            real(dp), intent(in)  :: x(2), centre(2)
            real(dp), intent(out) :: f, g(2), curv(2,2)
            real(dp) :: d(2)
            d         = x - centre
            f         = sum(d**2) + 0.1_dp*sum(d**4)
            g         = 2._dp*d + 0.4_dp*d**3
            curv      = 0._dp
            curv(1,1) = 2._dp + 1.2_dp*d(1)**2
            curv(2,2) = 2._dp + 1.2_dp*d(2)**2
        end subroutine terms

    end subroutine test_solve_begun_again

    ! THE ALIGNER

    ! Frames of a scene that drifts by a planted track, a non-integer step a frame along both axes, with noise of
    ! a given standard deviation, are aligned
    ! as whole frames given as spectra and as one patch cut from frames in real space: the track comes back in
    ! pixels of the frame, with its sign, zero at the fixed frame, whichever axis is the longer
    subroutine test_planted_tracks( ldim, noise, base_err )
        integer, intent(in) :: ldim(2)
        real,    intent(in) :: noise, base_err
        integer,                   parameter   :: NF = 13, FIXED = 7
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: spectra(:,:,:)
        real,                      allocatable :: vals(:,:,:)
        real    :: truth(NF,2), found(NF,2)
        integer :: i, source
        write(*,'(A)') 'test_planted_tracks'
        allocate(params, aligner, vals(ldim(1),ldim(2),NF))
        call fixture_params(params, 8., UNIFORM_CRIT)
        do i = 1,NF
            truth(i,:) = [0.47*real(i-FIXED), -0.31*real(i-FIXED)]
        end do
        call drifting_scene(21, truth, noise, vals)
        do source = 1,2
            call aligner%new(params, ldim, [1.,1.], [1.,1.], NF, reshape([1,1], [2,1]), 60., 0., FIXED, .true.)
            if( source == 1 )then
                call spectra_of(vals, spectra)
                call aligner%align(spectra, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_GLOBAL, 3))
            else
                call aligner%align(vals, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_GLOBAL, 3))
            endif
            call aligner%get_shifts(1, found)
            call assert_true(maxval(abs(found - truth)) <= base_err + TRUTH_MARGIN, 'a planted track of shifts is recovered')
            call assert_true(all(found(FIXED,:) == 0.), 'and is zero at the fixed frame')
            call assert_true(all(aligner%counts >= 0) .and. aligner%counts(COUNT_D_ROUNDS) <= MAXITS_DCORR .and. &
                &aligner%counts(COUNT_C_ROUNDS) <= MAXITS_CORR*MAXROUNDS .and. &
                &aligner%counts(COUNT_C_TRIALS) <= NF*MAXITS_CORR*MAXROUNDS .and. &
                &aligner%counts(COUNT_C_SOLVES_BOUND) == 0, 'within the bounds of its loops, no solve ending on its bound')
            call aligner%kill
            end do
    end subroutine test_planted_tracks

    ! Identical frames stay at rest, with and without the cubic over time (asked for, it needs twelve frames),
    ! on thin boxes and with a search far wider than the box
    subroutine test_zero_motion()
        integer,                   parameter   :: COUNTS(3) = [11,12,13], THIN(2,3) = reshape([64,64, 96,24, 24,96], [2,3])
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: spectra(:,:,:)
        real,                      allocatable :: vals(:,:,:), drift(:,:), found(:,:)
        integer :: icase, nframes, request, i
        write(*,'(A)') 'test_zero_motion'
        allocate(params, aligner)
        do icase = 1,size(COUNTS)
            nframes = COUNTS(icase)
            call fixture_params(params, merge(4., 10000., icase == 1), UNIFORM_CRIT)
            allocate(vals(THIN(1,icase),THIN(2,icase),nframes), drift(1,2), found(nframes,2))
            drift = 0.
            call drifting_scene(31, drift, 0., vals(:,:,1:1))
            do i = 2,nframes
                vals(:,:,i) = vals(:,:,1)
            end do
            call spectra_of(vals, spectra)
            do request = 1,2
                call aligner%new(params, THIN(:,icase), [1.,1.], [1.,1.], nframes, reshape([1,1], [2,1]), 60., 0., 2, request == 1)
                call assert_true(aligner%fitshifts .eqv. (request == 1 .and. nframes >= 12), &
                    &'the cubic over time is fitted when asked for and there are twelve frames')
                call aligner%align(spectra, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_GLOBAL, 4))
                call aligner%get_shifts(1, found)
                call assert_true(maxval(abs(found)) <= ERR_ZERO + TRUTH_MARGIN, 'identical frames stay at rest')
                call assert_true(ieee_is_finite(aligner%get_corr(1)) .and. aligner%get_corr(1) > 0.99, &
                    &'and correlate fully with their references')
                call aligner%kill
            end do
                deallocate(vals, drift, found)
        end do
    end subroutine test_zero_motion

    ! A solve is done for its reference only. Nine identical frames start the continuous stage out of place: two
    ! heavy ones together, six light ones together two pixels away, and the last, of hardly any weight, half-way.
    ! Against the first references that frame is at rest by symmetry while the others are not; the two groups
    ! then meet nearer the light ones, and it has to follow them: all frames end together
    subroutine test_frame_at_rest()
        integer,                   parameter   :: LDIM(2) = [96,80], NF = 9, FIXED = 1
        real,                      parameter   :: WEIGHTS(NF) = [3., 3., 1., 1., 1., 1., 1., 1., 0.012]/12.012
        real,                      parameter   :: START(NF)   = [0., 0., 2., 2., 2., 2., 2., 2., 1.]
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: spectra(:,:,:)
        real(dp) :: s(6), e_row, e_ref, step(NF)
        real     :: vals(LDIM(1),LDIM(2),NF), drift(1,2), shconst(2), found(NF,2)
        integer  :: i, n
        logical  :: done(1)
        write(*,'(A)') 'test_frame_at_rest'
        allocate(params, aligner)
        call fixture_params(params, 8., UNIFORM_CRIT)
        drift = 0.
        call drifting_scene(41, drift, 0., vals(:,:,1:1))
        do i = 2,NF
            vals(:,:,i) = vals(:,:,1)
        end do
        call spectra_of(vals, spectra)
        call aligner%new(params, LDIM, [1.,1.], [1.,1.], NF, reshape([1,1], [2,1]), 60., 0., FIXED, .false.)
        call aligner%alloc_batch(.true.)
        call aligner%fill_rows(aligner%cont, 1, spectra, aligner%wcont)
        aligner%frameweights(:,1) = WEIGHTS
        aligner%shifts(:,1,1)     = START
        aligner%shifts(:,2,1)     = 0.
        ! the step each frame's first solve is asked for: its gradient over its curvature along x
        n       = aligner%cont%ncomp
        shconst = PI/(real(LDIM)/2.)
        done    = .false.
        call aligner%shift_rows(aligner%cont, shconst, 1, 1, done)
        call aligner%sum_refs(n, 1, 1, done)
        do i = 1,NF
            call row_energies(aligner%cont%nh0, WEIGHTS(i), aligner%refs(:n,1), aligner%rows_sh(:n,i,1), e_row, e_ref)
            call row_shift_terms(aligner%cont%nh0, aligner%cont%hk, aligner%cont%runs, aligner%cont%hmax, aligner%cont%kmax, &
                &shconst, WEIGHTS(i), aligner%refs(:n,1), aligner%rows_sh(:n,i,1), [0._dp,0._dp], s)
            ! the gradient along x over the energies: a slope of the correlation a pixel
            step(i) = abs(s(2))/sqrt(e_row*e_ref)
        end do
        call assert_true(step(NF) < 1.e-4_dp .and. minval(step(:NF-1)) > 1.e-2_dp, &
            &'against the first references the last frame is at rest and the others are not')
        call aligner%align_continuous(1, 1, .false.)
        call aligner%get_shifts(1, found)
        call assert_true(maxval(abs(found)) <= ERR_REST + TRUTH_MARGIN, &
            &'the frame at rest followed the others once they had moved: all frames end together')
        call assert_int(0, aligner%counts(COUNT_C_SOLVES_BOUND), 'no solve of the nine frames ends on its bound of rounds')
        call aligner%kill
    end subroutine test_frame_at_rest

    ! The continuous stage from starts beyond the turn of the correlation's peak, where its Hessian is not
    ! positive definite: every other frame of a still scene starts 1.8 pixels to one side and 1.2 up or down,
    ! under noise of a given standard deviation, with equal weights. The frames come back to rest
    subroutine test_far_starts( noise, base_err )
        real, intent(in) :: noise, base_err
        integer,                   parameter   :: LDIM(2) = [96,80], NF = 12, FIXED = 6
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: spectra(:,:,:)
        real    :: vals(LDIM(1),LDIM(2),NF), drift(NF,2), found(NF,2)
        integer :: i
        write(*,'(A)') 'test_far_starts'
        allocate(params, aligner)
        call fixture_params(params, 8., UNIFORM_CRIT)
        drift = 0.
        call drifting_scene(91, drift, noise, vals)
        call spectra_of(vals, spectra)
        call aligner%new(params, LDIM, [1.,1.], [1.,1.], NF, reshape([1,1], [2,1]), 60., 0., FIXED, .false.)
        call aligner%alloc_batch(.true.)
        call aligner%fill_rows(aligner%cont, 1, spectra, aligner%wcont)
        aligner%frameweights = 1./real(NF)
        do i = 1,NF
            aligner%shifts(i,:,1) = merge(0., 1., mod(i,2) == 0 .or. i == FIXED) * [1.8, -1.2] * real(1 - 2*mod(i/2,2))
        end do
        call aligner%align_continuous(1, 1, .false.)
        call aligner%get_shifts(1, found)
        call assert_true(maxval(abs(found)) <= base_err + TRUTH_MARGIN, 'frames that start beyond the turn of their peak come back to it')
        call assert_int(0, aligner%counts(COUNT_C_SOLVES_BOUND), 'and no solve ends on its bound of rounds')
        call aligner%kill
    end subroutine test_far_starts

    ! Frames without energy, or whose reference has none, are not scored or moved: blank movies, one frame with
    ! signal, a blank frame among others, a frame of NaN, with weights learned and supplied. Every state stays
    ! finite, and a forced team gives the bits of one thread
    subroutine test_undefined_energies()
        use, intrinsic :: ieee_arithmetic, only: ieee_value, ieee_quiet_nan
        integer,                   parameter   :: LDIM(2) = [64,64], NF = 4, NCASES = 7
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        complex,                   allocatable :: spectra(:,:,:)
        real    :: vals(LDIM(1),LDIM(2),NF), signal(LDIM(1),LDIM(2),1), drift(1,2), supplied(NF)
        real    :: shifts(NF,2), weights(NF), saved_shifts(NF,2), saved_corrs(NF), saved_weights(NF)
        integer :: icase, team, i, saved_counts(NALIGN_COUNTS)
        !$ integer :: nthr_saved
        write(*,'(A)') 'test_undefined_energies'
        allocate(params, aligner)
        call fixture_params(params, 4., CORRW_CRIT)
        drift    = 0.
        supplied = 0.25
        call drifting_scene(51, drift, 0., signal)
        !$ nthr_saved = omp_get_max_threads()
        do icase = 1,NCASES
            vals = 0.
            do i = 1,NF
                if( icase == 2 .and. i == 2 ) vals(:,:,i) = signal(:,:,1)
                if( icase == 3 .and. i > 1 )  vals(:,:,i) = signal(:,:,1)
                if( icase == 6 .and. i < 4 )  vals(:,:,i) = signal(:,:,1)
                if( icase == 7 )              vals(:,:,i) = signal(:,:,1)
            end do
            if( icase == 6 ) vals(:,:,3) = -vals(:,:,3)
            call spectra_of(vals, spectra)
            if( icase == 7 ) spectra(:,:,1) = cmplx(ieee_value(0.,ieee_quiet_nan),0.)
            do team = 1,3,2
                !$ call omp_set_num_threads(team)
                call aligner%new(params, LDIM, [1.,1.], [1.,1.], NF, reshape([1,1], [2,1]), 16., 0., 2, .true.)
                if( icase >= 4 .and. icase <= 6 )then
                    call aligner%align(spectra, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 1), supplied)
                else
                    call aligner%align(spectra, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 1))
                endif
                call aligner%get_shifts(1, shifts)
                call aligner%get_weights(1, weights)
                call assert_true(all(ieee_is_finite(shifts)) .and. all(ieee_is_finite(aligner%corrs)) .and. &
                    &all(ieee_is_finite(weights)) .and. ieee_is_finite(aligner%get_corr(1)), &
                    &'frames without a defined score leave a finite state')
                if( icase <= 2 .or. icase == 7 )then
                    call assert_true(maxval(abs(shifts)) <= SMALLSHIFT .and. all(aligner%corrs == 0.) .and. all(weights == 0.), &
                        &'with no signal between frames no frame leaves its start, and the learned weights are zero')
                endif
                if( icase == 3 )then
                    call assert_true(aligner%corrs(1,1) == 0. .and. weights(1) == 0. .and. sum(weights(2:)) > 0., &
                        &'a blank frame among others has no score and no weight, and the others keep theirs')
                endif
                if( icase == 4 .or. icase == 5 )then
                    call assert_true(all(aligner%corrs == 0.) .and. all(weights == supplied), &
                        &'a blank patch keeps the weights it was given and scores nothing')
                endif
                if( team == 1 )then
                    saved_shifts  = shifts
                    saved_corrs   = aligner%corrs(:,1)
                    saved_weights = weights
                    saved_counts  = aligner%counts
                else
                    call assert_true(all(saved_shifts == shifts) .and. all(saved_corrs == aligner%corrs(:,1)) .and. &
                        &all(saved_weights == weights) .and. all(saved_counts == aligner%counts), &
                        &'a team of three gives the bits and the counts of one thread')
                endif
                call aligner%kill
            end do
            end do
        !$ call omp_set_num_threads(nthr_saved)
    end subroutine test_undefined_energies

    ! The start shifts are keyed draws: the same for a key, other for another movie, pass, patch or seed, and
    ! for the whole frames. An alignment of noisy patches, which its starts reach, has the same bits and counts
    ! for any team and after any other movie
    subroutine test_start_shift_draws()
        integer,                   parameter   :: LDIM(2) = [96,80], NF = 13, FIXED = 7, NPATCHES = 2
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        real    :: vals(LDIM(1),LDIM(2),NF), drift(NF,2), first(NF,2,NPATCHES), found(NF,2,NPATCHES)
        integer :: i, team, first_counts(NALIGN_COUNTS)
        !$ integer :: nthr_saved
        write(*,'(A)') 'test_start_shift_draws'
        allocate(params, aligner)
        call fixture_params(params, 8., CORRW_CRIT)
        do i = 1,NF
            drift(i,:) = [0.47*real(i-FIXED), -0.31*real(i-FIXED)]
        end do
        call drifting_scene(61, drift, 1., vals)
        ! two patches on the same pixels
        call aligner%new(params, LDIM, [1.,1.], [1.,1.], NF, reshape([1,1,1,1], [2,2]), 60., 0., FIXED, .true.)
        call aligner%start_shifts(rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 11), 1, NPATCHES, .false.)
        first = aligner%shifts
        call assert_true(any(first(:,:,1) /= first(:,:,2)), 'every patch draws its own start shifts')
        call assert_true(all(first(FIXED,:,:) == 0.) .and. maxval(abs(first)) <= 0.5*SMALLSHIFT, &
            &'within half a pixel of rest, the fixed frame at rest')
        call aligner%start_shifts(rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 12), 1, NPATCHES, .false.)
        call assert_true(any(aligner%shifts /= first), 'another movie of the same geometry starts from other shifts')
        call aligner%start_shifts(rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_RETRY, 11), 1, NPATCHES, .false.)
        call assert_true(any(aligner%shifts /= first), 'the retry on the halved grid draws its own')
        call aligner%start_shifts(rnd_scope_key(SEED + 1, RND_PROG_MOTION, RND_PASS_PATCH, 11), 1, NPATCHES, .false.)
        call assert_true(any(aligner%shifts /= first), 'another seed gives other start shifts')
        call aligner%start_shifts(rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 11), 1, 1, .true.)
        call assert_true(any(aligner%shifts(:,:,1) /= first(:,:,1)), 'so does the alignment of the whole frames')
        call aligner%start_shifts(rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 11), 1, NPATCHES, .false.)
        call assert_true(all(aligner%shifts == first), 'and a key gives its draws again')
        !$ nthr_saved = omp_get_max_threads()
        do team = 1,5,2
            !$ call omp_set_num_threads(team)
            call aligner%align(vals, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 12), [(1./real(NF), i=1,NF)])
            call aligner%align(vals, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 11), [(1./real(NF), i=1,NF)])
            if( team == 1 )then
                first        = aligner%shifts
                first_counts = aligner%counts
                call assert_true(any(first(:,:,1) /= first(:,:,2)), 'the starts reach the result: two patches on the same pixels differ')
            else
                found = aligner%shifts
                call assert_true(all(found == first) .and. all(aligner%counts == first_counts), &
                    &'a movie''s alignment has the same bits and counts for any team and after any movie')
            endif
        end do
        !$ call omp_set_num_threads(nthr_saved)
        call aligner%kill
    end subroutine test_start_shift_draws

    ! A movie cut into batches of any size gives the bytes of the movie in one batch: here six patches in
    ! batches of six, of four (the second filled up with two patches that are done from the start) and of one
    subroutine test_batch_sizes()
        integer,                   parameter   :: NF = 13, FIXED = 7, LDIM(2) = [208,150], LDIM_PATCH(2) = [96,80], NPATCH(2) = [3,2]
        integer,                   parameter   :: PER_BATCH(3) = [6,4,1]
        class(parameters),         allocatable :: params
        class(motion_align_batch), allocatable :: aligner
        real,                      allocatable :: vals(:,:,:)
        real           :: drift(NF,2), weights(NF), whole(NF,2,product(NPATCH)), corr(product(NPATCH))
        integer(int64) :: bytes_patch
        integer        :: corners(2,product(NPATCH)), counts(NALIGN_COUNTS), i, j, icase
        write(*,'(A)') 'test_batch_sizes'
        allocate(params, aligner, vals(LDIM(1),LDIM(2),NF))
        call fixture_params(params, 8., CORRW_CRIT)
        do i = 1,NF
            drift(i,:) = [0.47*real(i-FIXED), -0.31*real(i-FIXED)]
        end do
        call drifting_scene(71, drift, 1., vals)
        do j = 1,NPATCH(2)
            do i = 1,NPATCH(1)
                corners(:,(j-1)*NPATCH(1)+i) = 1 + [(i-1)*(LDIM(1)-LDIM_PATCH(1))/(NPATCH(1)-1), (j-1)*(LDIM(2)-LDIM_PATCH(2))/(NPATCH(2)-1)]
            end do
        end do
        weights = 1./real(NF)
        do icase = 1,size(PER_BATCH)
            call aligner%new(params, LDIM_PATCH, [1.,1.], [1.,1.], NF, corners, 60., 0., FIXED, .true.)
            ! the bound that lets a batch hold this many patches: the bytes of one patch's rows, and half as much
            call aligner%alloc_batch(.false.)
            bytes_patch = (4_int64*size(aligner%win) + 8_int64*size(aligner%spec) + 8_int64*size(aligner%rows) + &
                &8_int64*size(aligner%rows_sh) + 8_int64*size(aligner%refs) + 8_int64*size(aligner%cmaps) + &
                &4_int64*size(aligner%rmaps)) / aligner%npatches_batch
            aligner%batch_bytes = PER_BATCH(icase)*bytes_patch + bytes_patch/2
            call aligner%align(vals, rnd_scope_key(SEED, RND_PROG_MOTION, RND_PASS_PATCH, 5), weights)
            call assert_int(PER_BATCH(icase), aligner%npatches_batch, 'the byte bound sets the patches of a batch')
            if( icase == 1 )then
                whole  = aligner%shifts
                corr   = aligner%corr
                counts = aligner%counts
                ! the sign and the unit only: the frames are noisy and a window loses what drifts out of it
                call assert_true(maxval(abs(whole - spread(drift, 3, product(NPATCH)))) < 0.5, &
                    &'every patch of a rigidly drifting movie follows the drift')
            else
                ! a batch more runs its own rounds: the counts of rows, not of rounds, are the movie's
                call assert_true(all(aligner%shifts == whole) .and. all(aligner%corr == corr) .and. &
                    &all(pack(aligner%counts == counts, [.true.,.false.,.true.,.true.,.true.,.false.,.true.,.true.,.true.])), &
                    &'a movie in several batches has the shifts, correlations and counts of the movie in one')
            endif
            call aligner%kill
        end do
    end subroutine test_batch_sizes

end submodule simple_motion_align_batch_tester
