!@descr: unit tests of the PCG reconstructor's batch walk and accumulators (simple_reconstructor)
! The walk's prepared records are the base plane-value expression's words at any team and its locations plane_loc's
! (controls: another association, a rotation row one spacing off). Its right-hand side and density are the full-lattice
! accumulation's words in every kept row, in its order (rows, then samples ascending, a wrapping window in its place), for
! every range count and geometry, chunk cut, point group and team, at the edges and through a raw artifact (controls: the
! base's three-pass order, a range layer left out, the batch in reverse); end_accum's shell sums are team-independent.
submodule (simple_reconstructor) simple_reconstructor_tester
use, intrinsic :: iso_fortran_env, only: int32
use simple_test_utils
implicit none

integer,  parameter   :: TW_BOXES(2) = [16, 32]
integer,  parameter   :: TW_NP       = 20 ! particles: chunks cut at several places
integer,  parameter   :: TW_ZERO     = 5  ! a particle of weight zero: its samples are empty
integer,  parameter   :: TW_CUT      = 7  ! the batch given in two calls
! the lattice's operators against the walk of every operator, relative rms of the sums and of the weights
real(dp), parameter   :: LATOPS_TOL_B = 1.6d-4, LATOPS_TOL_D = 2.4d-5
! the teams the word-for-word identities run at, set by the entry: one thread and a team of three in the gate,
! every team of one to four in the library suite, which also walks box 32 without a transfer function
integer,  parameter   :: TW_TEAMS_GATE(2) = [1, 3], TW_TEAMS_LIB(4) = [1, 2, 3, 4]
integer,  allocatable :: tw_teams(:)
logical :: tw_box32_noctf = .false.
character(len=2), parameter :: TW_PGRPS(2) = ['c1', 'd2']
integer,          parameter :: TW_SEED     = 4711
real,             parameter :: TW_SMPD     = 2.0

contains

    ! Compare the actual transform paths on asymmetric, fixed-seed inputs at a non-power-of-two size.
    module subroutine test_rec_device_operators(device)
        use simple_pcg_workspace, only: pcg_step_norms
        class(rec_device), intent(inout) :: device
        integer,              parameter   :: N = 18, M = OSMPL_PAD_FAC*N
        real,                 parameter   :: TOL = 2.e-5
        class(reconstructor), allocatable :: op
        type(pcg_step_norms) :: step
        complex              :: packed(M/2+1,M,M)
        real                 :: re(M/2+1,M,M), im(M/2+1,M,M), diag(M/2+1,M,M)
        real                 :: x(N,N,N), expected(N,N,N), actual(N,N,N)
        real(dp)             :: rr, hh, bh, rho
        integer              :: j, k, iprior
        call set_fixed_seed(TW_SEED)
        allocate(op)
        call op%new(N,TW_SMPD,lambda=0.7,fft_nthreads=1)
        call op%begin_reduction()
        call random_number(re)
        call random_number(im)
        packed = cmplx(re - 0.5, im - 0.5)
        ! Make both self-conjugate frequency planes Hermitian, including their Nyquist corners.
        do k=1,M
            do j=1,M
                packed(1,j,k) = cmplx(re(1,j,k) + re(1,modulo(1-j,M)+1,modulo(1-k,M)+1), &
                    &im(1,j,k) - im(1,modulo(1-j,M)+1,modulo(1-k,M)+1))
                packed(M/2+1,j,k) = 0.5 * packed(1,j,k)
            enddo
        enddo
        do k=op%lims3(3,1),op%lims3(3,2)
            do j=op%lims3(2,1),op%lims3(2,2)
                op%b_work(0:M/2,j,k) = packed(:,modulo(j,M)+1,modulo(k,M)+1)
            enddo
        enddo
        expected = op%fold_half_and_ifft(op%b_work)
        call op%pack_half_accum(op%b_work, packed)
        call device%fold_rhs(packed,actual)
        call assert_true(norm2(actual-expected) < TOL*norm2(expected), 'GPU folded RHS matches the host inverse and crop')

        diag = abs(packed) + 0.25
        op%Khat = diag
        ! Bound the deapodization's condition number and exercise the guarded divide.
        op%dep1d = [(0.75 + 0.25*cos(TWOPI*real(j-1)/M),j=1,M)]
        op%dep1d(1) = 0.
        call op%finalize_khat()
        call device%finalize_kernel(diag,op%dep1d,REC_DEPOSITION_FLOOR)
        call assert_true(norm2(diag*op%padsc**2-op%Khat) < TOL*norm2(op%Khat), 'GPU finalized kernel matches the host FFT')

        call random_number(x)
        x = x - 0.5
        op%precond = abs(packed) + 0.1
        op%ml_prior = abs(real(packed)) + 0.2
        expected = op%apply_fourier_diagonal(x,op%precond)
        actual = x
        call device%filter(actual,op%precond)
        call assert_true(norm2(actual-expected) < TOL*norm2(expected), 'GPU spectral filter matches host Fourier diagonal')

        call op%set_window_sphere(real(N)/3.)
        call op%set_op_mode(REC_OP_KERNEL)
        op%l_precond = .true.
        do iprior=0,1
            op%l_ml_prior = iprior == 1
            expected = op%apply_normal(x)
            op%b_rhs = expected
            call op%load_device(device,x)
            call device%residual(.true.,rr,hh,bh)
            call assert_true(sqrt(rr) < TOL*norm2(expected), 'GPU Hx matches host for allocated prior, active flag '//int2str(iprior))
            call device%finish(actual)
        enddo
        op%b_rhs = x
        expected = op%apply_precond(x)
        actual = 0.
        call op%load_device(device,actual)
        call device%residual(.false.,rr,hh,bh)
        rho = device%precondition()
        call assert_true(abs(rho-op%dot_real_volume(x,expected)) < TOL*abs(rho), 'GPU preconditioned dot matches the host')
        call device%first_direction()
        ! Starting at zero, a unit step along z returns the whole preconditioned vector.
        call device%advance(1.,.true.,.false.,step)
        call device%finish(actual)
        call assert_true(norm2(actual-expected) < TOL*norm2(expected), 'GPU preconditioner matches the host voxel by voxel')
        call op%kill()
        call test_rec_device_held(device)
    end subroutine

    ! The operator kept on the device from its finalize against the same operator loaded for every solve, for two
    ! operators in the device's two slots: the base solve, the solve on another support and the regularized solve
    ! give the same solution to the bit, and the kept kernel's sums are the host's. A device that keeps none is skipped.
    ! The two slots' shipped maps, left on the device, then feed the nonuniform filter's (test_kept_pair_bank)
    subroutine test_rec_device_held( device )
        class(rec_device), intent(inout) :: device
        integer,              parameter   :: BX = 32, NITS = 3, NSLOT = 2
        real,                 parameter   :: SUM_TOL = 1.e-5
        class(reconstructor), allocatable :: loaded, kept
        type(pcg_solver_outcome) :: outcome
        type(oris)               :: os
        complex,          allocatable :: y(:,:,:)
        real,             allocatable :: w(:), isig2(:), dl(:,:,:), dk(:,:,:), xl(:,:,:), xk(:,:,:), hist(:), xcf(:,:,:), fsc(:)
        class(gpu_array), allocatable :: map1, map2
        real,             allocatable :: x1(:,:,:), x2(:,:,:)
        real    :: pmin(2), pmax(2), l1(2), rms(2)
        integer :: islot, npos(2), niters_done, s
        call device%allow_hold(.true.)
        if( .not. device%holds() )then
            write(*,'(A)') '    this device keeps no operator: the kept operator''s test is skipped'
            return
        endif
        do islot = 1, NSLOT
            allocate(loaded, kept)
            call make_particles(BX, .true., loaded, os, y, w, isig2)
            call loaded%set_window_sphere(real(BX) / 3.)
            call loaded%begin_accum
            call loaded%accumulate_batch(y, TW_NP, 1)
            deallocate(y, w, isig2)
            call make_particles(BX, .true., kept, os, y, w, isig2)
            call kept%set_window_sphere(real(BX) / 3.)
            call kept%begin_accum
            call kept%accumulate_batch(y, TW_NP, 1)
            deallocate(y, w, isig2)
            if( islot == 2 )then
                ! another operator than the first slot's
                loaded%b_work   = 0.5 * loaded%b_work
                loaded%acc_work = 1.5 * loaded%acc_work
                kept%b_work     = 0.5 * kept%b_work
                kept%acc_work   = 1.5 * kept%acc_work
            endif
            call assert_true(all(loaded%b_work == kept%b_work) .and. all(loaded%acc_work == kept%acc_work),&
                &'both operators start from the same sums')
            call loaded%end_accum(.true., dl, device=device)
            call kept%end_accum(.true., dk, device=device, slot=islot)
            call loaded%set_op_mode(REC_OP_KERNEL)
            call kept%set_op_mode(REC_OP_KERNEL)
            call assert_true(kept%l_dev_op .and. .not. loaded%l_dev_op, 'one operator is kept on the device, one loaded')
            call assert_false(allocated(kept%Khat) .or. allocated(kept%b_rhs), 'the kept operator''s kernel and right-hand side are not on the host')
            allocate(xl(BX,BX,BX), xk(BX,BX,BX), source=0.)
            call loaded%solve_accum(xl, maxits=NITS, rtol=0., outcome=outcome, device=device)
            call kept%solve_accum(xk, maxits=NITS, rtol=0., outcome=outcome, device=device)
            call assert_true(any(xk /= 0.) .and. all(xl == xk), 'the base solve from the kept operator, slot '//int2str(islot))
            ! the same sums on another support
            call loaded%set_window_sphere(real(BX) / 4.)
            call kept%set_window_sphere(real(BX) / 4.)
            call loaded%project_finalized_rhs(.true.)
            call kept%project_finalized_rhs(.true.)
            xl = 0.
            xk = 0.
            call loaded%solve_accum(xl, maxits=NITS, rtol=0., outcome=outcome, device=device)
            ! the shipped map stays on the device beside its copy on the host
            if( islot == 1 )then
                call kept%solve_accum(xk, maxits=NITS, rtol=0., outcome=outcome, device=device, kept=map1)
                x1 = xk
            else
                call kept%solve_accum(xk, maxits=NITS, rtol=0., outcome=outcome, device=device, kept=map2)
                x2 = xk
            endif
            call assert_true(any(xk /= 0.) .and. all(xl == xk), 'the solve on another support, slot '//int2str(islot))
            ! the regularized twin of the same operator
            allocate(fsc(kept%Rnat))
            do s = 1, kept%Rnat
                fsc(s) = 1. / (1. + exp((real(s) - 0.6 * real(kept%Rnat)) / 4.))
            enddo
            call loaded%set_ml_prior(fsc, 1., 20.)
            call kept%set_ml_prior(fsc, 1., 20.)
            call loaded%regularize_finalized(dl)
            call kept%regularize_finalized(dk)
            call loaded%get_ml_prior_stats(npos(1), pmin(1), pmax(1), l1(1), rms(1))
            call kept%get_ml_prior_stats(npos(2), pmin(2), pmax(2), l1(2), rms(2), device=device)
            call assert_true(npos(1) == npos(2) .and. pmin(1) == pmin(2) .and. pmax(1) == pmax(2), 'the prior''s own statistics')
            call assert_true(abs(l1(1) - l1(2)) <= SUM_TOL * l1(1) .and. abs(rms(1) - rms(2)) <= SUM_TOL * rms(1),&
                &'the kept kernel''s sums are the host''s, slot '//int2str(islot))
            call solve_regularized(loaded, xl, 1, hist, niters_done, outcome, xcf, device=device)
            call solve_regularized(kept, xk, 1, hist, niters_done, outcome, xcf, device=device)
            call assert_true(any(xk /= 0.) .and. all(xl == xk), 'the regularized solve from the kept operator, slot '//int2str(islot))
            call loaded%kill
            call kept%kill
            deallocate(loaded, kept, xl, xk, fsc)
            if( allocated(hist) ) deallocate(hist)
            if( allocated(xcf)  ) deallocate(xcf)
        enddo
        call os%kill
        call assert_true(allocated(map1) .and. allocated(map2), 'a kept solve leaves its shipped map on the device')
        if( allocated(map1) .and. allocated(map2) )then
            call assert_true(map1%nbytes == 4_int64 * size(x1, kind=int64), 'the kept map counts a volume''s bytes')
            call test_kept_pair_bank(x1, x2, map1, map2)
            call map1%kill
            call map2%kill
            deallocate(map1, map2)
        endif
        ! a device that keeps nothing leaves no map behind
        call device%allow_hold(.false.)
        allocate(loaded)
        call make_particles(BX, .true., loaded, os, y, w, isig2)
        call loaded%set_window_sphere(real(BX) / 3.)
        call loaded%begin_accum
        call loaded%accumulate_batch(y, TW_NP, 1)
        call loaded%end_accum(.true., dl, device=device)
        call loaded%set_op_mode(REC_OP_KERNEL)
        allocate(xl(BX,BX,BX), source=0.)
        call loaded%solve_accum(xl, maxits=1, rtol=0., outcome=outcome, device=device, kept=map1)
        call assert_false(allocated(map1), 'a device not allowed to keep leaves no map on the GPU')
        call loaded%kill
        call os%kill
    end subroutine test_rec_device_held

    ! The nonuniform filter's device given the pair another device left on the GPU against the same pair uploaded:
    ! the same labels and costs to the bit for fewer bytes sent; the halves swapped, one half alone and a pair of
    ! another box are refused
    subroutine test_kept_pair_bank( even, odd, kept_even, kept_odd )
        use simple_nu_filter_device,         only: nu_filter_device
        use simple_nu_filter_device_factory, only: make_nu_filter_device
        use simple_gpu_traffic,              only: gpu_traffic, GPU_SENT_VOLUMES
        real,             intent(in) :: even(:,:,:), odd(:,:,:)
        class(gpu_array), intent(in) :: kept_even, kept_odd
        integer,                 parameter   :: NRUNG = 2
        class(nu_filter_device), allocatable :: nud
        character(len=:),        allocatable :: message
        type(gpu_traffic),       target      :: traffic
        logical,                 allocatable :: lmask(:,:,:)
        integer,                 allocatable :: lab_up(:,:,:), lab_kept(:,:,:)
        real,                    allocatable :: wtabs(:,:), own_up(:,:), raw_up(:,:), own_kept(:,:), raw_kept(:,:)
        integer(int64) :: sent(3)
        real           :: radii(NRUNG), sigma0, gap_up, gap_kept, d2
        integer        :: n, i, j, k, sh, status, nsupp, h
        n = size(even,1)
        h = n / 2
        call traffic%new
        call make_nu_filter_device(-1_int64, traffic, nud, status, message)
        call assert_true(status == 0, 'the filter''s device is made beside the PCG''s: '//message)
        if( status /= 0 ) return
        allocate(lmask(n,n,n), lab_up(n,n,n), lab_kept(n,n,n), wtabs(0:n,NRUNG))
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    d2 = real((i - h - 1)**2 + (j - h - 1)**2 + (k - h - 1)**2)
                    lmask(i,j,k) = d2 <= (real(n) / 3.)**2
                enddo
            enddo
        enddo
        nsupp = count(lmask)
        allocate(own_up(nsupp,NRUNG), raw_up(nsupp,NRUNG), own_kept(nsupp,NRUNG), raw_kept(nsupp,NRUNG))
        do sh = 0, n
            wtabs(sh,1) = exp(-(real(sh) / 4.)**2)
            wtabs(sh,2) = exp(-(real(sh) / 9.)**2)
        enddo
        radii  = [3., 2.]
        sigma0 = sqrt(sum((even - odd)**2) / real(size(even)))
        sent(1) = traffic%bytes_sent(GPU_SENT_VOLUMES)
        call nud%bank(even, odd, even, odd, lmask, wtabs, NRUNG, radii, sigma0, 1. / epsilon(1.), status, message)
        if( status == 0 ) call nud%levels(lab_up, gap_up, own_up, raw_up, status, message)
        call assert_true(status == 0, 'the bank of the uploaded pair: '//message)
        sent(2) = traffic%bytes_sent(GPU_SENT_VOLUMES)
        call nud%bank(even, odd, even, odd, lmask, wtabs, NRUNG, radii, sigma0, 1. / epsilon(1.), status, message, &
            &kept_even=kept_even, kept_odd=kept_odd)
        if( status == 0 ) call nud%levels(lab_kept, gap_kept, own_kept, raw_kept, status, message)
        call assert_true(status == 0, 'the bank of the pair kept on the GPU: '//message)
        sent(3) = traffic%bytes_sent(GPU_SENT_VOLUMES)
        call assert_true(any(lab_up > 1) .and. all(lab_up == lab_kept) .and. gap_up == gap_kept, &
            &'the kept pair gives the uploaded pair''s labels and gap')
        call assert_true(all(own_up == own_kept) .and. all(raw_up == raw_kept), 'and its costs, to the bit')
        call assert_true((sent(2) - sent(1)) - (sent(3) - sent(2)) == 8_int64 * int(n, int64)**3, &
            &'the kept pair saves the upload of two volumes')
        call nud%bank(even, odd, even, odd, lmask, wtabs, NRUNG, radii, sigma0, 1. / epsilon(1.), status, message, &
            &kept_even=kept_odd, kept_odd=kept_even)
        call assert_true(status /= 0, 'the kept halves swapped are refused')
        write(*,'(4x,a)') 'swapped: '//message
        call nud%bank(even, odd, even, odd, lmask, wtabs, NRUNG, radii, sigma0, 1. / epsilon(1.), status, message, &
            &kept_even=kept_even)
        call assert_true(status /= 0, 'one kept half without the other is refused')
        call nud%bank(even(:h,:h,:h), odd(:h,:h,:h), even(:h,:h,:h), odd(:h,:h,:h), lmask(:h,:h,:h), wtabs, NRUNG, radii, &
            &sigma0, 1. / epsilon(1.), status, message, kept_even=kept_even, kept_odd=kept_odd)
        call assert_true(status /= 0, 'a kept pair of another box is refused')
        write(*,'(4x,a)') 'another box: '//message
        call test_soften_envelope(nud)
        call nud%kill
        deallocate(nud)
        call traffic%kill
    end subroutine test_kept_pair_bank

    ! An envelope's passes through soften_envelope with the filter's device against the mask's own: the soft field,
    ! the binary field and the grown field equal to the bit, with the holes filled and as a density envelope's; a
    ! labyrinth, whose reach the device gives up, comes out as the host's all the same
    subroutine test_soften_envelope( nud )
        use simple_image_msk,        only: image_msk
        use simple_nu_filter_device, only: nu_filter_device
        use simple_nu_state_filter,  only: soften_envelope
        class(nu_filter_device), intent(inout) :: nud
        integer, parameter   :: NB = 32
        integer, allocatable :: field(:,:,:), maze(:,:,:)
        integer :: i, j, k, r2
        allocate(field(NB,NB,NB), maze(NB,NB,NB), source=0)
        do k = 1, NB
            do j = 1, NB
                do i = 1, NB
                    r2 = (i - 15)**2 + (j - 17)**2 + (k - 16)**2
                    if( r2 >= 16 .and. r2 <= 49 ) field(i,j,k) = 1
                end do
            end do
        end do
        field(24:29,3:6,20:27) = 1
        call compare(field, .true., 2, 4, 'the holes filled')
        call compare(field, .false., 3, 5, 'a density envelope''s passes')
        do k = 2, NB, 2
            maze(:,:,k) = 1
            maze(merge(1, NB, mod(k, 4) == 0),merge(1, NB, mod(k, 4) == 0),k) = 0
        end do
        do j = 2, NB, 2
            maze(:,j,1:NB:2) = 1
            maze(merge(1, NB, mod(j, 4) == 0),j,1:NB:2) = 0
        end do
        call compare(maze, .true., 1, 3, 'a labyrinth, left to the host')

    contains

        subroutine compare( binary, l_fill, grow, edge, what )
            integer,          intent(in) :: binary(:,:,:), grow, edge
            logical,          intent(in) :: l_fill
            character(len=*), intent(in) :: what
            type(image_msk) :: on_host, on_dev
            type(image)     :: dil_host, dil_dev
            integer, allocatable :: bin_host(:,:,:), bin_dev(:,:,:)
            call on_host%new_bimg([NB,NB,NB], 1.)
            call on_host%set_imat(binary)
            call on_dev%new_bimg([NB,NB,NB], 1.)
            call on_dev%set_imat(binary)
            call on_host%soften(l_fill, grow, edge, dil_host)
            call soften_envelope(on_dev, l_fill, grow, edge, nud, dil_dev)
            call on_host%get_imat(bin_host)
            call on_dev%get_imat(bin_dev)
            call assert_true(any(on_host%get_rmat() > 0.) .and. all(on_dev%get_rmat() == on_host%get_rmat()), &
                &'the envelope through the device is the mask''s own to the bit; '//what)
            call assert_true(all(bin_dev == bin_host) .and. all(dil_dev%get_rmat() == dil_host%get_rmat()), &
                &'and so are its binary field and its grown field; '//what)
            call on_host%kill_bimg
            call on_dev%kill_bimg
            call dil_host%kill
            call dil_dev%kill
        end subroutine compare

    end subroutine test_soften_envelope

    module subroutine run_all_reconstructor_tests()
        write(*,'(A)') '**** running all PCG reconstructor tests ****'
        tw_teams       = TW_TEAMS_GATE
        tw_box32_noctf = .false.
        write(*,'(A)') 'test_plane_value_records'
        call test_plane_value_records()
        write(*,'(A)') 'test_row_sample_loc'
        call test_row_sample_loc()
        write(*,'(A)') 'test_walk_identity'
        call test_walk_identity()
        write(*,'(A)') 'test_complete_accumulation'
        call test_complete_accumulation()
        write(*,'(A)') 'test_half_edges'
        call test_half_edges()
        write(*,'(A)') 'test_walk_planted_reverse'
        call test_walk_planted_reverse()
        write(*,'(A)') 'test_zeroed_accumulators'
        call test_zeroed_accumulators()
        write(*,'(A)') 'test_no_work_image'
        call test_no_work_image()
        write(*,'(A)') 'test_raw_half_reductions'
        call test_raw_half_reductions()
        call test_raw_readers_at_once()
        write(*,'(A)') 'test_raw_nested_mate'
        call test_raw_nested_mate()
        write(*,'(A)') 'test_part_half_ball'
        call test_part_half_ball()
        write(*,'(A)') 'test_part_slots'
        call test_part_slots()
        write(*,'(A)') 'test_shell_statistics'
        call test_shell_statistics()
        write(*,'(A)') 'test_accum_bytes'
        call test_accum_bytes()
        call test_lattice_operators()
        deallocate(tw_teams)
    end subroutine run_all_reconstructor_tests

    ! the word-for-word identities at every team of one to four, and the box-32 walks without a transfer function
    module subroutine run_all_reconstructor_lib_tests()
        write(*,'(A)') '**** running all PCG reconstructor library tests ****'
        tw_teams       = TW_TEAMS_LIB
        tw_box32_noctf = .true.
        write(*,'(A)') 'test_plane_value_records'
        call test_plane_value_records()
        write(*,'(A)') 'test_walk_identity'
        call test_walk_identity()
        write(*,'(A)') 'test_complete_accumulation'
        call test_complete_accumulation()
        write(*,'(A)') 'test_half_edges'
        call test_half_edges()
        write(*,'(A)') 'test_zeroed_accumulators'
        call test_zeroed_accumulators()
        write(*,'(A)') 'test_shell_statistics'
        call test_shell_statistics()
        deallocate(tw_teams)
        tw_box32_noctf = .false.
    end subroutine run_all_reconstructor_lib_tests

    ! the size of an accumulating half against the bytes the operator holds after begin_accum, at two boxes: every
    ! allocatable component of the operator and its lattice, so a new array without its term fails; and the walk's
    ! plane values below and at the chunk cap
    ! The lattice's operators applied to the finished accumulators give what the walk over every operator of the group
    ! gives, for planes of real images (each sample the conjugate of its mate), to the rounding of the window's weights
    ! at a sample and at its image, with a transfer function and without. c2, c4, d2, d4 and o whole, d3 by its
    ! two-fold; c3 and t have none and are walked whole. Planted: an operator left out
    subroutine test_lattice_operators()
        integer,              parameter   :: BX       = 32
        character(len=2),     parameter   :: PGRPS(8) = ['c2', 'c4', 'd2', 'd4', 'c3', 'd3', 't ', 'o ']
        integer,              parameter   :: NLATS(8) = [2, 4, 4, 8, 1, 2, 1, 24]
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:), bfull(:,:,:), bfold(:,:,:)
        real,                 allocatable :: w(:), isig2(:), dfull(:,:,:), dfold(:,:,:)
        type(oris)         :: os
        type(sym)          :: se
        character(len=140) :: msg
        real(dp)           :: eb, ed
        integer            :: ipg, i, h, k, nlat, nonly, ictf
        allocate(op)
        do ipg = 1, size(PGRPS)
            call se%new(trim(PGRPS(ipg)))
            do ictf = 1, 2
                call make_particles(BX, ictf == 1, op, os, y, w, isig2)
                ! planes of real images
                do i = 1, TW_NP
                    do h = 0, op%lims2(1,2)
                        do k = op%lims2(2,1), op%lims2(2,2)
                            if( h == 0 .and. k > 0 ) cycle
                            y(-h,-k,i) = conjg(y(h,k,i))
                        enddo
                    enddo
                    y(0,0,i) = cmplx(real(y(0,0,i)), 0.)
                enddo
                call op%set_sym(se, .true.)
                nlat = op%nlat
                call assert_int(NLATS(ipg), nlat, 'the lattice''s operators of '//trim(PGRPS(ipg)))
                call assert_int(se%get_nsym(), op%ncos * op%nlat, 'cosets times lattice operators make the group; '//trim(PGRPS(ipg)))
                call op%begin_accum
                call op%accumulate_batch(y(:,:,1:TW_CUT), TW_CUT, 1)
                call op%accumulate_batch(y(:,:,TW_CUT+1:), TW_NP - TW_CUT, TW_CUT + 1)
                call op%apply_lattice_ops
                call op%get_raw_accum(bfold, dfold)
                ! every operator walked
                call op%set_sym(se)
                call assert_int(1, op%nlat, 'a caller that does not ask walks every operator; '//trim(PGRPS(ipg)))
                call op%begin_accum
                call op%accumulate_batch(y, TW_NP, 1)
                call op%get_raw_accum(bfull, dfull)
                call accum_distance(op, bfold, dfold, bfull, dfull, eb, ed, nonly)
                write(msg,'(a,a,a,l1,2(a,es9.2),a,i0)') 'operators on the finished grid = every operator walked; ', trim(PGRPS(ipg)),&
                    &' ctf ', ictf == 1, ' B ', eb, ' D ', ed, ' voxels on one side only ', nonly
                write(*,'(4x,a)') trim(msg)
                call assert_true(eb <= LATOPS_TOL_B .and. ed <= LATOPS_TOL_D .and. nonly == 0, trim(msg))
                if( nlat > 1 )then
                    ! planted: the last lattice operator left out
                    call op%set_sym(se, .true.)
                    op%nlat = op%nlat - 1
                    call op%begin_accum
                    call op%accumulate_batch(y, TW_NP, 1)
                    call op%apply_lattice_ops
                    call op%get_raw_accum(bfold, dfold)
                    call accum_distance(op, bfold, dfold, bfull, dfull, eb, ed, nonly)
                    write(*,'(4x,a,2es9.2)') 'planted, an operator left out: B, D ', eb, ed
                    call assert_true(eb > 30.d0 * LATOPS_TOL_B .and. ed > 30.d0 * LATOPS_TOL_D, 'planted: an operator left out is seen; '//trim(PGRPS(ipg)))
                endif
            enddo
        enddo
        call op%kill
    end subroutine test_lattice_operators

    ! relative rms distance of two raw accumulators on the rows their readers take, and the voxels zero in one only
    subroutine accum_distance( op, b1, d1, b2, d2, eb, ed, nonly )
        class(reconstructor), intent(in)  :: op
        complex,              intent(in)  :: b1(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):), b2(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):)
        real,                 intent(in)  :: d1(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):), d2(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):)
        real(dp),             intent(out) :: eb, ed
        integer,              intent(out) :: nonly
        real(dp) :: sb, sd, nb, nd
        integer  :: h, k, m, hh
        sb = 0.d0; sd = 0.d0; nb = 0.d0; nd = 0.d0
        nonly = 0
        do m = op%lims3(3,1), op%lims3(3,2)
            do k = op%lims3(2,1), op%lims3(2,2)
                do hh = 0, op%lims3(1,2)
                    h = hh
                    if( hh == op%lims3(1,2) ) h = op%lims3(1,1)
                    sb = sb + real(abs(b1(h,k,m) - b2(h,k,m)), dp)**2
                    nb = nb + real(abs(b2(h,k,m)), dp)**2
                    sd = sd + real(d1(h,k,m) - d2(h,k,m), dp)**2
                    nd = nd + real(d2(h,k,m), dp)**2
                    if( (d1(h,k,m) == 0.) .neqv. (d2(h,k,m) == 0.) ) nonly = nonly + 1
                enddo
            enddo
        enddo
        eb = sqrt(sb / max(nb, 1.d-300))
        ed = sqrt(sd / max(nd, 1.d-300))
    end subroutine accum_distance

    subroutine test_accum_bytes()
        integer,              parameter   :: BOXES(2) = [16, 32]
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:)
        real,                 allocatable :: w(:), isig2(:)
        type(oris)     :: os
        integer(int64) :: held, n2
        integer        :: ib
        do ib = 1, size(BOXES)
            allocate(op)
            call make_particles(BOXES(ib), .true., op, os, y, w, isig2)
            call op%begin_accum
            call assert_true(.not. op%wimg_exists, 'an accumulating half makes no work image')
            held = held_now(op)
            call assert_true(held == reconstructor_accum_bytes(BOXES(ib), TW_SMPD, 1, TW_NP), &
                &'reconstructor_accum_bytes is the bytes an accumulating half holds, box '//int2str(BOXES(ib)))
            call op%kill
            call os%kill
            deallocate(op)
        enddo
        ! a finalized half, with and without the kernel
        do ib = 1, size(BOXES)
            allocate(op)
            call make_particles(BOXES(ib), .true., op, os, y, w, isig2)
            call op%begin_accum
            call op%accumulate_batch(y, TW_NP, 1)
            call op%end_accum(ib == 2)
            call assert_true(held_now(op) == reconstructor_finalized_bytes(BOXES(ib), TW_SMPD, 1, TW_NP, ib == 2, .false.), &
                &'reconstructor_finalized_bytes is the bytes a finalized half holds, box '//int2str(BOXES(ib)))
            call op%kill
            call os%kill
            deallocate(op)
        enddo
        n2 = 33_int64**2
        call assert_true(reconstructor_walk_bytes(32, TW_NP) == 12_int64 * n2 * TW_NP, 'the walk holds a small batch whole')
        n2 = 257_int64**2
        call assert_true(reconstructor_walk_bytes(256, 500) == 12_int64 * n2 * (REC_ACC_CHUNK_BYTES / (12_int64 * n2)), &
            &'the walk cuts a large batch at its chunk')

    contains

        integer(int64) function held_now( o ) result( h )
            class(reconstructor), intent(in) :: o
            h = bytes_r3(o%env) + bytes_r3(o%invenv) + bytes_r3(o%acc_work) + bytes_r3(o%b_rhs) + &
                &bytes_r3(o%b_rhs_nosupp) + bytes_r3(o%precond) + bytes_r3(o%Khat) + bytes_r3(o%ml_prior) + &
                &bytes_r3(o%mask) + bytes_r3(o%window) + bytes_r3(o%rotmats) + bytes_r3(o%symmats)
            if( allocated(o%b_work)        ) h = h + 8_int64 * size(o%b_work, kind=int64)
            if( allocated(o%ctfparms)      ) h = h + size(o%ctfparms, kind=int64) * storage_size(o%ctfparms) / 8
            if( allocated(o%shifts)        ) h = h + 4_int64 * size(o%shifts, kind=int64)
            if( allocated(o%spafreqsq_lut) ) h = h + 4_int64 * size(o%spafreqsq_lut, kind=int64)
            if( allocated(o%ang_lut)       ) h = h + 4_int64 * size(o%ang_lut, kind=int64)
            if( allocated(o%shell_lut)     ) h = h + 4_int64 * size(o%shell_lut, kind=int64)
            h = h + bytes_r1(o%inv_sig2) + bytes_r1(o%rsqrt_sig2) + bytes_r1(o%wts) + bytes_r1(o%sqrt_wts) + &
                &bytes_r1(o%ml_fsc) + bytes_r1(o%dep1d)
            if( allocated(o%wrap) ) h = h + 4_int64 * size(o%wrap, kind=int64)
            if( allocated(o%hrow) ) h = h + 4_int64 * size(o%hrow, kind=int64)
            if( o%wimg_exists ) h = h + 8_int64 * product(int(o%wimg%get_array_shape(), int64))
        end function held_now

        integer(int64) function bytes_r3( a )
            real, allocatable, intent(in) :: a(:,:,:)
            bytes_r3 = 0_int64
            if( allocated(a) ) bytes_r3 = 4_int64 * size(a, kind=int64)
        end function bytes_r3

        integer(int64) function bytes_r1( a )
            real, allocatable, intent(in) :: a(:)
            bytes_r1 = 0_int64
            if( allocated(a) ) bytes_r1 = 4_int64 * size(a, kind=int64)
        end function bytes_r1

    end subroutine test_accum_bytes

    ! the walk's prepared records against the base expression (base_plane_values) word for word, at the teams of
    ! tw_teams: CTF on, off and flipped (which must change them), weights (one zero), a noise spectrum, boxes 16 and 32.
    ! Planted controls: the weighted value, then |T|^2, formed in another association order must each differ
    subroutine test_plane_value_records()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:), wref(:,:)
        real,                 allocatable :: w(:), isig2(:), pv(:,:,:,:), aref(:,:), pv_ctf(:,:,:,:)
        type(oris)         :: os
        character(len=120) :: msg
        integer(int64)     :: nd, ndc(2)
        integer            :: ibx, ictf, it, ib, nthr_prev, iplant
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(op)
        do ibx = 1,size(TW_BOXES)
            do ictf = 1,3
                call make_particles(TW_BOXES(ibx), ictf /= 2, op, os, y, w, isig2)
                ! the third pass flips every particle's CTF
                if( ictf == 3 ) op%ctfparms(:)%ctfflag = CTFFLAG_FLIP
                allocate(pv(3, op%lims2(2,1):op%lims2(2,2), op%lims2(1,1):op%lims2(1,2), TW_NP))
                allocate(wref(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2)))
                allocate(aref(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2)))
                do it = 1,size(tw_teams)
                    !$ call omp_set_num_threads(tw_teams(it))
                    pv = -1.
                    call op%prepare_chunk(y, TW_NP, 1, pv)
                    nd  = 0_int64
                    ndc = 0_int64
                    do ib = 1,TW_NP
                        call base_plane_values(op, ib, y(:,:,ib), wref, aref, 0)
                        nd = nd + record_diff(op, pv(:,:,:,ib), wref, aref)
                        do iplant = 1,2
                            call base_plane_values(op, ib, y(:,:,ib), wref, aref, iplant)
                            ndc(iplant) = ndc(iplant) + record_diff(op, pv(:,:,:,ib), wref, aref)
                        enddo
                    enddo
                    write(msg,'(a,i0,a,i0,a,i0)') 'records = base expression word for word: box ', TW_BOXES(ibx),&
                        &' ctf case ', ictf, ' team ', tw_teams(it)
                    call assert_true(nd == 0_int64, trim(msg))
                    if( ictf /= 2 )then
                        write(msg,'(a,i0,a,i0,a,i0)') 'planted controls (weighted value; |T|^2) differ: box ',&
                            &TW_BOXES(ibx), ' ctf case ', ictf, ' team ', tw_teams(it)
                        call assert_true(ndc(1) > 0_int64 .and. ndc(2) > 0_int64, trim(msg))
                    endif
                enddo
                if( ictf == 1 ) pv_ctf = pv
                if( ictf == 3 )then
                    call assert_true(any(transfer(pv, [0_int32]) /= transfer(pv_ctf, [0_int32])),&
                        &'a flipped CTF changes the records')
                    deallocate(pv_ctf)
                endif
                !$ call omp_set_num_threads(nthr_prev)
                deallocate(pv, wref, aref)
                call op%kill
                call os%kill
            enddo
        enddo
        deallocate(op)
    end subroutine test_plane_value_records

    ! the base's plane-value step (its expression before the records), serially over one plane:
    ! the reference of test_plane_value_records. iplant 1 (2) forms the weighted value (|T|^2) in another association
    ! order, the planted controls (without the CTF only copies remain, which they do not change)
    subroutine base_plane_values( op, iptcl, y_plane, weighted, absT2, iplant )
        class(reconstructor), intent(in)  :: op
        integer,              intent(in)  :: iptcl
        complex,              intent(in)  :: y_plane(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2))
        complex,              intent(out) :: weighted(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2))
        real,                 intent(out) :: absT2(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2))
        integer,              intent(in)  :: iplant
        type(ctf)     :: tfun
        type(ctfvars) :: ctfvals
        complex       :: tval
        real          :: cval, arg, sw, sum_df, diff_df, angast, wl, half_wl2_cs
        real          :: accc, phc, cterm, df, phsh, s2
        integer       :: h, k, shell
        logical       :: l_ctf, l_flip
        l_ctf  = op%ctfparms(iptcl)%ctfflag /= CTFFLAG_NO
        l_flip = op%ctfparms(iptcl)%ctfflag == CTFFLAG_FLIP
        if( l_ctf )then
            tfun = ctf(op%ctfparms(iptcl)%smpd, op%ctfparms(iptcl)%kv, op%ctfparms(iptcl)%cs, op%ctfparms(iptcl)%fraca)
            call tfun%init(op%ctfparms(iptcl)%dfx, op%ctfparms(iptcl)%dfy, op%ctfparms(iptcl)%angast)
            ctfvals     = tfun%get_ctfvars(op%ctfparms(iptcl)%phshift)
            wl          = ctfvals%wl
            half_wl2_cs = 0.5 * wl * wl * ctfvals%cs
            sum_df      = ctfvals%dfx + ctfvals%dfy
            diff_df     = ctfvals%dfx - ctfvals%dfy
            angast      = ctfvals%angast
            accc        = ctfvals%amp_contr_const
            phc         = ctfvals%phshift
        endif
        do k = op%lims2(2,1),op%lims2(2,2)
            do h = op%lims2(1,1),op%lims2(1,2)
                if( h*h + k*k > op%sqlp )then
                    weighted(h,k) = cmplx(0.,0.)
                    absT2(h,k)    = 0.
                    cycle
                endif
                if( .not. op%l_use_ctf )then
                    weighted(h,k) = y_plane(h,k)
                    absT2(h,k)    = 1.0
                    cycle
                endif
                cval = 1.0
                if( l_ctf )then
                    s2    = op%spafreqsq_lut(h,k)
                    cterm = cos(2.0 * (op%ang_lut(h,k) - angast))
                    df    = 0.5 * (sum_df + cterm * diff_df)
                    phsh  = PI * wl * s2 * (df - half_wl2_cs * s2)
                    cval  = sin(phsh + phc + accc)
                    if( l_flip ) cval = abs(cval)
                endif
                shell = op%shell_lut(h,k)
                arg   = 2.0 * PI * (real(h) * op%shifts(1,iptcl) + real(k) * op%shifts(2,iptcl)) / real(op%box)
                sw    = op%sqrt_wts(iptcl) * op%rsqrt_sig2(shell)
                tval  = cval * cmplx(cos(arg), sin(arg)) * sw
                weighted(h,k) = conjg(tval) * y_plane(h,k) * sw
                absT2(h,k)    = cval * cval * op%wts(iptcl) * op%inv_sig2(shell)
                if( iplant == 1 ) weighted(h,k) = conjg(tval) * (y_plane(h,k) * sw)
                if( iplant == 2 ) absT2(h,k)    = cval * (cval * op%wts(iptcl)) * op%inv_sig2(shell)
            enddo
        enddo
    end subroutine base_plane_values

    ! the words of one plane's records that differ from the reference values
    integer(int64) function record_diff( op, pv, weighted, absT2 ) result( nd )
        class(reconstructor), intent(in) :: op
        real,                 intent(in) :: pv(3, op%lims2(2,1):op%lims2(2,2), op%lims2(1,1):op%lims2(1,2))
        complex,              intent(in) :: weighted(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2))
        real,                 intent(in) :: absT2(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2))
        integer :: h, k
        nd = 0_int64
        do h = op%lims2(1,1),op%lims2(1,2)
            do k = op%lims2(2,1),op%lims2(2,2)
                if( transfer(pv(1,k,h), 0_int32) /= transfer(real(weighted(h,k)), 0_int32) ) nd = nd + 1_int64
                if( transfer(pv(2,k,h), 0_int32) /= transfer(aimag(weighted(h,k)), 0_int32) ) nd = nd + 1_int64
                if( transfer(pv(3,k,h), 0_int32) /= transfer(absT2(h,k), 0_int32) ) nd = nd + 1_int64
            enddo
        enddo
    end function record_diff

    ! the walk's location (row_sample_loc) against plane_loc on the rows of a box-256 disk, for random,
    ! symmetry-copied and rounding-critical rotations. Planted control: the rotation's first row one spacing off differs
    subroutine test_row_sample_loc()
        integer,              parameter   :: BX = 32, RDISK = 128
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:)
        real,                 allocatable :: w(:), isig2(:), rots(:,:,:)
        type(oris)         :: os
        type(sym)          :: se
        character(len=200) :: msg
        real               :: loc(3), ref(3), rctl(3,3)
        integer(int64)     :: nsmp, nmiss, nctl
        integer            :: i, g, h, k, kmax, nrot, ir
        allocate(op)
        call se%new('d2')
        call make_particles(BX, .false., op, os, y, w, isig2)
        call op%set_sym(se)
        allocate(rots(3,3,TW_NP * op%nsym + 16))
        nrot = 0
        do i = 1,TW_NP
            do g = 1,op%nsym
                nrot = nrot + 1
                rots(:,:,nrot) = matmul(op%rotmats(:,:,i), op%symmats(:,:,g))
            enddo
        enddo
        do i = 1,16
            nrot = nrot + 1
            rots(:,:,nrot) = rounding_rotation(op, i)
        enddo
        nsmp  = 0_int64
        nmiss = 0_int64
        nctl  = 0_int64
        do ir = 1,nrot
            do h = -RDISK,RDISK
                kmax = int(sqrt(real(RDISK * RDISK - h * h)))
                rctl      = rots(:,:,ir)
                rctl(1,:) = nearest(rctl(1,:), 1.)
                do k = -kmax,kmax
                    ref  = plane_loc(op, h, k, rots(:,:,ir), 0.)
                    loc  = op%sample_loc(op%padf, h, k, rots(:,:,ir))
                    nsmp = nsmp + 1_int64
                    if( any(loc /= ref) ) nmiss = nmiss + 1_int64
                    loc  = op%sample_loc(op%padf, h, k, rctl)
                    if( any(loc /= ref) ) nctl = nctl + 1_int64
                enddo
            enddo
        enddo
        write(msg,'(a,i0,a,i0)') 'the walk''s location is plane_loc''s value: samples ', nsmp, ' differing ', nmiss
        call assert_true(nmiss == 0_int64, trim(msg))
        write(msg,'(a,i0)') 'planted control: the rotation''s first row one spacing off differs: samples ', nctl
        call assert_true(nctl > 0_int64, trim(msg))
        call op%kill
        call se%kill
        call os%kill
        deallocate(op, y, w, isig2, rots)
    end subroutine test_row_sample_loc

    ! the walk against the complete accumulation (accumulate_fullrow), word for word: every range count along both
    ! indices (box 16), thin ranges at the ends and in the middle, chunks of 1, 3 and all particles, the rule, two calls;
    ! boxes 16 and 32, c1 and d2, CTF on and off (box 32 without CTF in the library suite only), the teams of tw_teams
    subroutine test_walk_identity()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:), bref(:,:,:)
        real,                 allocatable :: w(:), isig2(:), dref(:,:,:)
        integer,              allocatable :: bounds(:)
        type(oris)         :: os
        type(sym)          :: se
        character(len=200) :: msg
        integer            :: ibx, ipg, ictf, it, idx, il, nthr_prev, n, lo, nr, ich, idxu, nru
        integer            :: chunks(3)
        logical            :: l_ctf
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(op)
        chunks = [1, 3, TW_NP]
        do ibx = 1,size(TW_BOXES)
            do ipg = 1,size(TW_PGRPS)
                call se%new(TW_PGRPS(ipg))
                do ictf = 1,2
                    l_ctf = ictf == 1
                    ! in the gate the larger box adds lattice size, not another transfer-function branch
                    if( ibx == 2 .and. .not. l_ctf .and. .not. tw_box32_noctf ) cycle
                    call make_particles(TW_BOXES(ibx), l_ctf, op, os, y, w, isig2)
                    call op%set_sym(se)
                    !$ call omp_set_num_threads(1)
                    call accumulate_fullrow(op, y, TW_NP, 1, bref, dref)
                    n  = op%wlims(2) - op%wlims(1) + 1
                    lo = op%wlims(1)
                    if( ibx == 1 .and. l_ctf )then
                        ! every range count, the teams and the chunks in turn
                        do idx = 2,3
                            do nr = 1,n
                                it  = mod(nr - 1, size(tw_teams)) + 1
                                ich = chunks(mod(nr - 1, size(chunks)) + 1)
                                !$ call omp_set_num_threads(tw_teams(it))
                                call op%begin_accum
                                call op%accumulate_walk(y, TW_NP, 1, idx_force=idx, bounds_force=equal_ranges(lo, n, nr),&
                                    &chunk_max=ich)
                                write(msg,'(2a,4(a,i0))') 'walk = complete accumulation word for word: ', TW_PGRPS(ipg),&
                                    &' index ', idx, ' ranges ', nr, ' chunk ', ich, ' team ', tw_teams(it)
                                call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                            enddo
                        enddo
                    endif
                    do it = 1,size(tw_teams)
                        !$ call omp_set_num_threads(tw_teams(it))
                        do idx = 2,3
                            do il = 1,6
                                select case(il)
                                    case(1)
                                        bounds = [lo, lo + n]
                                    case(2)
                                        bounds = equal_ranges(lo, n, 3)
                                    case(3)
                                        bounds = equal_ranges(lo, n, n)
                                    case(4)
                                        ! one layer at either end, the dense middle in one range
                                        bounds = [lo, lo + 1, lo + 2, lo + n/2, lo + n - 1, lo + n]
                                    case(5)
                                        ! one-layer ranges in the dense middle
                                        bounds = [lo, lo + n/2 - 1, lo + n/2, lo + n/2 + 1, lo + n]
                                    case DEFAULT
                                        ! two-layer ranges at the ends, where windows wrap
                                        bounds = [lo, lo + 2, lo + 4, lo + n - 4, lo + n - 2, lo + n]
                                end select
                                ich = chunks(mod(il - 1, size(chunks)) + 1)
                                call op%begin_accum
                                call op%accumulate_walk(y, TW_NP, 1, idx_force=idx, bounds_force=bounds, chunk_max=ich)
                                write(msg,'(a,a,a,l1,6(a,i0))') 'walk = complete accumulation word for word: ',&
                                    &TW_PGRPS(ipg), ' ctf ', l_ctf, ' box ', TW_BOXES(ibx), ' index ', idx, ' layout ', il,&
                                    &' ranges ', size(bounds) - 1, ' chunk ', ich, ' team ', tw_teams(it)
                                call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                            enddo
                        enddo
                        ! the rule: its own range count, one range, three ranges
                        do nr = -1,3,2
                            call op%begin_accum
                            if( nr < 0 )then
                                call op%accumulate_batch(y, TW_NP, 1, ranges_used=nru, index_used=idxu)
                            else
                                call op%accumulate_walk(y, TW_NP, 1, nranges=max(1, nr), nr_used=nru, idx_used=idxu)
                            endif
                            write(msg,'(a,a,a,l1,4(a,i0))') 'the rule = complete accumulation word for word: ',&
                                &TW_PGRPS(ipg), ' ctf ', l_ctf, ' box ', TW_BOXES(ibx), ' ranges ', nru, ' index ', idxu,&
                                &' team ', tw_teams(it)
                            call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                            call assert_true(idxu == 2 .or. idxu == 3, 'the rule reports a lattice index')
                        enddo
                        ! the batch in two calls
                        call op%begin_accum
                        call op%accumulate_batch(y(:,:,1:TW_CUT), TW_CUT, 1)
                        call op%accumulate_batch(y(:,:,TW_CUT+1:), TW_NP - TW_CUT, TW_CUT + 1)
                        write(msg,'(a,a,a,l1,2(a,i0))') 'two calls = complete accumulation word for word: ',&
                            &TW_PGRPS(ipg), ' ctf ', l_ctf, ' box ', TW_BOXES(ibx), ' team ', tw_teams(it)
                        call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                        ! the rule per chunk of three: the index may change from chunk to chunk
                        call op%begin_accum
                        call op%accumulate_walk(y, TW_NP, 1, nranges=3, chunk_max=3)
                        call assert_true(differing_words(op, bref, dref) == 0_int64, 'the rule per chunk of three: word for word')
                    enddo
                    !$ call omp_set_num_threads(nthr_prev)
                    call op%kill
                    call os%kill
                enddo
                call se%kill
            enddo
        enddo
        deallocate(op)
    end subroutine test_walk_identity

    ! the walk is the complete accumulation word for word where rounding decides a window's range (rounding_rotation),
    ! on Euler angles on 90-degree grids (in-plane angles of 180 degrees among them) and random ones; c1, c4 and d2,
    ! the teams of tw_teams. Planted controls: the base's three-pass order and a range layer left out must differ
    subroutine test_complete_accumulation()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer,              parameter   :: BX       = 32
        character(len=2),     parameter   :: PGRPS(3) = ['c1', 'c4', 'd2']
        character(len=8),     parameter   :: KINDS(3) = ['rounding', 'grid    ', 'random  ']
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:), bref(:,:,:), bctl(:,:,:)
        real,                 allocatable :: w(:), isig2(:), dref(:,:,:), dctl(:,:,:)
        type(oris)         :: os
        type(ori)          :: o
        type(sym)          :: se
        character(len=200) :: msg
        real               :: rot(3,3), e3
        integer            :: i, ipg, ik, it, idx, n, lo, nthr_prev, nr
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(op)
        call o%new(.true.)
        do ipg = 1,size(PGRPS)
            call se%new(PGRPS(ipg))
            do ik = 1,size(KINDS)
                call make_particles(BX, .true., op, os, y, w, isig2)
                lo = op%wlims(1)
                n  = op%wlims(2) - lo + 1
                if( ik < 3 )then
                    do i = 1,TW_NP
                        if( ik == 1 )then
                            rot = rounding_rotation(op, i)
                        else
                            e3 = 90. * real(mod(i / 4, 4))
                            if( mod(i, 2) == 0 ) e3 = 180.
                            call o%set_euler([90. * real(mod(i, 4)), 9. * real(i), e3])
                            rot = o%get_mat()
                        endif
                        op%rotmats(:,:,i) = rot
                    enddo
                endif
                call op%set_sym(se)
                !$ call omp_set_num_threads(1)
                call accumulate_fullrow(op, y, TW_NP, 1, bref, dref)
                do it = 1,size(tw_teams)
                    !$ call omp_set_num_threads(tw_teams(it))
                    do idx = 2,3
                        do nr = 1,3
                            call op%begin_accum
                            select case(nr)
                                case(1)
                                    call op%accumulate_walk(y, TW_NP, 1, idx_force=idx, bounds_force=equal_ranges(lo, n, n))
                                case(2)
                                    call op%accumulate_walk(y, TW_NP, 1, idx_force=idx,&
                                        &bounds_force=equal_ranges(lo, n, 5), chunk_max=3)
                                case DEFAULT
                                    call op%accumulate_walk(y, TW_NP, 1, idx_force=idx, bounds_force=[lo, lo + 24,&
                                        &lo + 25, lo + 26, lo + n])
                            end select
                            write(msg,'(4a,3(a,i0))') 'walk = complete accumulation word for word: ', trim(KINDS(ik)),&
                                &' ', PGRPS(ipg), ' index ', idx, ' layout ', nr, ' team ', tw_teams(it)
                            call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                        enddo
                    enddo
                    call op%begin_accum
                    call op%accumulate_batch(y, TW_NP, 1)
                    write(msg,'(5a,i0)') 'the rule = complete accumulation word for word: ', trim(KINDS(ik)), ' ',&
                        &PGRPS(ipg), ' team ', tw_teams(it)
                    call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                enddo
                if( ik == 3 )then
                    ! the end ranges' rim merge is exercised: windows that reach the first layer only by wrapping
                    do idx = 2,3
                        write(msg,'(2a,i0)') 'the fixture reaches an end range by wrapping windows only: ', PGRPS(ipg),&
                            &idx
                        call assert_true(rim_only_windows(op, idx, lo, lo) > 0, trim(msg))
                    enddo
                    ! the comparison sees the order: the walk against the base's three passes
                    call accumulate_fullrow(op, y, TW_NP, 1, bctl, dctl, l_base_order=.true.)
                    write(msg,'(2a)') 'planted control: the walk differs from the base''s three-pass order: ', PGRPS(ipg)
                    call assert_true(differing_words(op, bctl, dctl) > 0_int64, trim(msg))
                    ! a range boundary moved by one layer without its deposits
                    do idx = 2,3
                        write(msg,'(2a,i0)') 'the walk''s ranges called one by one = complete accumulation: ',&
                            &PGRPS(ipg), idx
                        call assert_true(walk_gapped(op, y, idx, lo + n/2, .false., bref, dref) == 0_int64, trim(msg))
                        write(msg,'(2a,i0)') 'planted control: a range layer left out differs: ', PGRPS(ipg), idx
                        call assert_true(walk_gapped(op, y, idx, lo + n/2, .true., bref, dref) > 0_int64, trim(msg))
                    enddo
                endif
                !$ call omp_set_num_threads(nthr_prev)
                call op%kill
                call os%kill
            enddo
            call se%kill
        enddo
        call o%kill
        deallocate(op)
    end subroutine test_complete_accumulation

    ! the half accumulator at the lattice's edges (in-plane rotations reach the lowest and the highest h and h = 0): the
    ! walk at the teams of tw_teams, c1 and d2, and the raw artifact reduced into a second operator, against the
    ! full-lattice accumulation. Controls: the low end's taps on the mate row dropped; the mate row dropped on reading
    subroutine test_half_edges()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer,              parameter   :: BX         = 32
        character(len=2),     parameter   :: PGRPS(2)   = ['c1', 'd2']
        character(len=*),     parameter   :: PROVENANCE = 'reconstructor_tester'
        class(reconstructor), allocatable :: op, op2
        complex,              allocatable :: y(:,:,:), bref(:,:,:), bctl(:,:,:)
        real,                 allocatable :: w(:), isig2(:), dref(:,:,:), dctl(:,:,:)
        type(oris)         :: os
        type(sym)          :: se
        type(string)       :: fname
        character(len=200) :: msg
        real               :: rot(3,3), th, loc(3)
        integer            :: i, g, h, k, i0(3), ipg, it, idx, n, lo, nthr_prev, ncls(4), cnt
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(op)
        do ipg = 1,size(PGRPS)
            call se%new(PGRPS(ipg))
            call make_particles(BX, .true., op, os, y, w, isig2)
            do i = 1,TW_NP
                th  = deg2rad(2. * real(i - 1))
                rot = 0.
                rot(1,1) =  cos(th)
                rot(1,2) =  sin(th)
                rot(2,1) = -sin(th)
                rot(2,2) =  cos(th)
                rot(3,3) =  1.
                op%rotmats(:,:,i) = rot
            enddo
            call op%set_sym(se)
            ! the fixture reaches every edge: non-wrapping windows at the lowest h, wrapping ones below it and past
            ! the highest h, windows across h = 0
            ncls = 0
            do i = 1,TW_NP
                if( op%wts(i) == 0. ) cycle
                do g = 1,op%nsym
                    rot = matmul(op%rotmats(:,:,i), op%symmats(:,:,g))
                    do h = op%lims2(1,1),op%lims2(1,2)
                        do k = op%lims2(2,1),op%lims2(2,2)
                            if( h*h + k*k > op%sqlp ) cycle
                            loc = plane_loc(op, h, k, rot, 0.)
                            i0  = nint(loc) - op%iwinsz
                            if( win_below_fold(op, i0) ) cycle
                            if( i0(1) == op%wlims(1) .and. .not. win_wraps(op, i0) ) ncls(1) = ncls(1) + 1
                            if( i0(1) <  op%wlims(1) ) ncls(2) = ncls(2) + 1
                            if( i0(1) + op%wdim - 1 > op%wlims(2) ) ncls(3) = ncls(3) + 1
                            if( i0(1) <= 0 .and. i0(1) + op%wdim - 1 >= 0 ) ncls(4) = ncls(4) + 1
                        enddo
                    enddo
                enddo
            enddo
            write(msg,'(a,a,4(a,i0))') 'the edge fixture reaches every edge: ', PGRPS(ipg), ' lowest h ', ncls(1),&
                &' below it ', ncls(2), ' past the highest ', ncls(3), ' across h = 0 ', ncls(4)
            call assert_true(all(ncls > 0), trim(msg))
            lo = op%wlims(1)
            n  = op%wlims(2) - lo + 1
            !$ call omp_set_num_threads(1)
            call accumulate_fullrow(op, y, TW_NP, 1, bref, dref)
            call accumulate_fullrow(op, y, TW_NP, 1, bctl, dctl, l_drop_low_mate=.true.)
            do it = 1,size(tw_teams)
                !$ call omp_set_num_threads(tw_teams(it))
                call op%begin_accum
                call op%accumulate_walk(y, TW_NP, 1, idx_force=3, bounds_force=equal_ranges(lo, n, n))
                write(msg,'(3a,i0)') 'edges: walk of one-layer ranges = full-lattice accumulation word for word: ',&
                    &PGRPS(ipg), ' team ', tw_teams(it)
                call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                write(msg,'(3a,i0)') 'edges, planted control: the reference without the low end''s mate taps differs: ',&
                    &PGRPS(ipg), ' team ', tw_teams(it)
                call assert_true(differing_words(op, bctl, dctl) > 0_int64, trim(msg))
                do idx = 2,3
                    call op%begin_accum
                    call op%accumulate_walk(y, TW_NP, 1, idx_force=idx, bounds_force=equal_ranges(lo, n, 3))
                    write(msg,'(3a,i0,a,i0)') 'edges: walk = full-lattice accumulation word for word: ', PGRPS(ipg),&
                        &' index ', idx, ' team ', tw_teams(it)
                    call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
                enddo
                call op%begin_accum
                call op%accumulate_batch(y, TW_NP, 1)
                write(msg,'(3a,i0)') 'edges: the rule = full-lattice accumulation word for word: ', PGRPS(ipg),&
                    &' team ', tw_teams(it)
                call assert_true(differing_words(op, bref, dref) == 0_int64, trim(msg))
            enddo
            ! the raw artifact carries rows 0 to lims3(1,2) - 1 and the mate
            fname = string('tmp_rec_raw_edges.bin')
            call op%write_raw_accum(fname, 1, 0, 1, 1, TW_NP, PROVENANCE)
            allocate(op2)
            call op2%new(BX, TW_SMPD)
            call op2%begin_reduction
            call op2%add_raw_accum(fname, 1, 0, 1, 1, PROVENANCE, cnt)
            call del_file(fname)
            write(msg,'(2a)') 'edges: the reference has a nonzero mate row: ', PGRPS(ipg)
            call assert_true(any(dref(op%lims3(1,1),:,:) /= 0.), trim(msg))
            write(msg,'(2a)') 'edges: the raw artifact reduced = full-lattice accumulation word for word: ', PGRPS(ipg)
            call assert_true(cnt == TW_NP .and. differing_words(op2, bref, dref, l_artifact_rows=.true.) == 0_int64, trim(msg))
            op2%b_work(op2%lims3(1,2),:,:)   = cmplx(0.,0.)
            op2%acc_work(op2%lims3(1,2),:,:) = 0.
            write(msg,'(2a)') 'edges, planted control: the reduced artifact without its mate row differs: ', PGRPS(ipg)
            call assert_true(differing_words(op2, bref, dref, l_artifact_rows=.true.) > 0_int64, trim(msg))
            call op2%kill
            deallocate(op2)
            !$ call omp_set_num_threads(nthr_prev)
            call op%kill
            call os%kill
            call se%kill
        enddo
        deallocate(op)
    end subroutine test_half_edges

    ! the planted control: the same particles in reverse order, walked with the same ranges, differ from the complete
    ! accumulation in forward order (the comparison sees the order of the sums), and equal it in reverse order
    subroutine test_walk_planted_reverse()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer,              parameter   :: BX = 32
        class(reconstructor), allocatable :: ref, rev
        complex,              allocatable :: y(:,:,:), bref(:,:,:), brev(:,:,:)
        real,                 allocatable :: w(:), isig2(:), dref(:,:,:), drev(:,:,:)
        type(oris) :: os, osr
        type(ori)  :: o
        type(sym)  :: se
        integer    :: i, n, lo, nthr_prev
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(ref, rev)
        call se%new('d2')
        call make_particles(BX, .true., ref, os, y, w, isig2)
        call ref%set_sym(se)
        call accumulate_fullrow(ref, y, TW_NP, 1, bref, dref)
        call osr%new(TW_NP, .true.)
        call o%new(.true.)
        do i = 1,TW_NP
            call os%get_ori(TW_NP - i + 1, o)
            call osr%set_ori(i, o)
        enddo
        call rev%new(BX, TW_SMPD)
        call rev%set_sym(se)
        call rev%prep_particles(osr, use_ctf=.true., inv_sig2=isig2, weights=w(TW_NP:1:-1))
        n  = rev%wlims(2) - rev%wlims(1) + 1
        lo = rev%wlims(1)
        !$ call omp_set_num_threads(4)
        call rev%begin_accum
        call rev%accumulate_walk(y(:,:,TW_NP:1:-1), TW_NP, 1, idx_force=3, bounds_force=equal_ranges(lo, n, 4))
        call assert_true(differing_words(rev, bref, dref) > 0_int64, 'planted control: the batch in reverse differs')
        call accumulate_fullrow(rev, y(:,:,TW_NP:1:-1), TW_NP, 1, brev, drev)
        call assert_true(differing_words(rev, brev, drev) == 0_int64, 'the reverse walk = the reverse complete accumulation')
        !$ call omp_set_num_threads(nthr_prev)
        call o%kill
        call osr%kill
        call os%kill
        call se%kill
        call ref%kill
        call rev%kill
        deallocate(ref, rev)
    end subroutine test_walk_planted_reverse

    ! begin_accum zeroes both accumulators, word for word, at the teams of tw_teams, also after a batch
    subroutine test_zeroed_accumulators()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:)
        real,                 allocatable :: w(:), isig2(:)
        type(oris) :: os
        integer    :: it, nthr_prev
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(op)
        call make_particles(32, .true., op, os, y, w, isig2)
        do it = 1,size(tw_teams)
            !$ call omp_set_num_threads(tw_teams(it))
            call op%begin_accum
            call assert_true(nonzero_words(op) == 0_int64, 'begin_accum leaves zeros word for word')
            call op%accumulate_batch(y, TW_NP, 1)
            call assert_true(nonzero_words(op) > 0_int64, 'a batch adds to the accumulators')
            call op%begin_accum
            call assert_true(nonzero_words(op) == 0_int64, 'begin_accum after a batch leaves zeros word for word')
        enddo
        !$ call omp_set_num_threads(nthr_prev)
        call op%kill
        call os%kill
        deallocate(op)
    end subroutine test_zeroed_accumulators

    ! an operator that prepares, accumulates and writes its raw accumulators makes no work image; end_accum does
    subroutine test_no_work_image()
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:)
        real,                 allocatable :: w(:), isig2(:)
        type(oris)   :: os
        type(string) :: fname
        allocate(op)
        call make_particles(32, .true., op, os, y, w, isig2)
        call assert_true(.not. op%wimg_exists, 'prep_particles makes no work image')
        call op%begin_accum
        call op%accumulate_batch(y, TW_NP, 1)
        fname = 'reconstructor_tester_raw.bin'
        call op%write_raw_accum(fname, 1, 0, 1, 1, TW_NP, 'reconstructor_tester')
        call assert_true(.not. op%wimg_exists, 'no work image after the batch and the raw write')
        call op%end_accum(.false.)
        call assert_true(op%wimg_exists, 'end_accum makes the work image it transforms with')
        call del_file(fname)
        call fname%kill
        call op%kill
        call os%kill
        deallocate(op)
    end subroutine test_no_work_image

    ! Two readers stream distinct halves concurrently, summing their parts in order on separate units.
    subroutine test_raw_half_reductions()
        integer,              parameter   :: BOX = 8, NPARTS = 2
        character(len=*),     parameter   :: PROVENANCE = 'reconstructor_tester'
        character(len=4),     parameter   :: HALVES(2)  = ['even', 'odd ']
        class(reconstructor), allocatable :: source, even, odd
        type(string) :: fnames(NPARTS,2)
        complex      :: rhs
        integer      :: half, part, repeat, counts(NPARTS,2)
        allocate(source, even, odd)
        call source%new(BOX, TW_SMPD)
        call source%begin_reduction
        do half = 1, 2
            do part = 1, NPARTS
                fnames(part,half) = string('tmp_rec_raw_')//trim(HALVES(half))//'_'//int2str(part)//'.bin'
                rhs = cmplx(half * part, -half * part)
                source%b_work(0,0,0) = rhs
                source%acc_work(0,0,0) = 2. * real(rhs)
                call source%write_raw_accum(fnames(part,half), 1, half-1, part, NPARTS, half, PROVENANCE)
            enddo
        enddo
        call source%kill
        call even%new(BOX, TW_SMPD)
        call odd%new(BOX, TW_SMPD)
        do repeat = 1, 16
            call even%begin_reduction
            call odd%begin_reduction
            !$omp parallel sections num_threads(2) default(shared) private(part)
            !$omp section
            do part = 1, NPARTS
                call even%add_raw_accum(fnames(part,1), 1, 0, part, NPARTS, PROVENANCE, counts(part,1))
            enddo
            !$omp section
            do part = 1, NPARTS
                call odd%add_raw_accum(fnames(part,2), 1, 1, part, NPARTS, PROVENANCE, counts(part,2))
            enddo
            !$omp end parallel sections
            call assert_true(all(counts(:,1) == 1) .and. all(counts(:,2) == 2), 'concurrent reads keep the part counts by half')
            call assert_true(even%b_work(0,0,0) == cmplx(3.,-3.) .and. even%acc_work(0,0,0) == 6., &
                &'concurrent reduction sums the even half RHS and density')
            call assert_true(odd%b_work(0,0,0) == cmplx(6.,-6.) .and. odd%acc_work(0,0,0) == 12., &
                &'concurrent reduction sums the odd half RHS and density')
        enddo
        do half = 1, 2
            do part = 1, NPARTS
                call del_file(fnames(part,half))
            enddo
        enddo
        call even%kill
        call odd%kill
    end subroutine test_raw_half_reductions

    ! Two halves' threads, each opening, reading and closing its own artifact by both readers over and over: every
    ! contribution arrives. A read outside the files' lock crashes the runtime in some runs of this length, not in all
    subroutine test_raw_readers_at_once()
        integer,              parameter   :: BOX = 8, NREADERS = 2, NROUNDS = 4000
        character(len=*),     parameter   :: PROVENANCE = 'reconstructor_tester'
        class(reconstructor), allocatable :: source, readers(:)
        type(string) :: fnames(NREADERS)
        complex      :: rhs
        integer      :: it, round, n, n_weighted, nwrong
        allocate(source, readers(NREADERS))
        call source%new(BOX, TW_SMPD)
        call source%begin_reduction
        do it = 1, NREADERS
            fnames(it) = string('tmp_rec_raw_at_once_'//int2str(it)//'.bin')
            source%b_work(0,0,0)   = cmplx(it, -it)
            source%acc_work(0,0,0) = 2. * real(it)
            call source%write_raw_accum(fnames(it), 1, 0, 1, 1, it, PROVENANCE)
            call readers(it)%new(BOX, TW_SMPD)
            call readers(it)%begin_reduction
        enddo
        nwrong = 0
        !$omp parallel do num_threads(NREADERS) default(shared) private(it,round,n,n_weighted) reduction(+:nwrong) &
        !$omp schedule(static,1) proc_bind(close)
        do it = 1, NREADERS
            do round = 1, NROUNDS
                ! the same part again, as the first of a new reduction
                readers(it)%reduction_next_part = 1
                call readers(it)%add_raw_accum(fnames(it), 1, 0, 1, 1, PROVENANCE, n)
                call readers(it)%add_raw_accum_weighted(fnames(it), 1, 0, 1, 1, PROVENANCE, 1., n_weighted)
                if( n /= it .or. n_weighted /= it ) nwrong = nwrong + 1
            enddo
        enddo
        !$omp end parallel do
        call assert_int(0, nwrong, 'readers at once take their own artifacts'' counts')
        nwrong = 0
        do it = 1, NREADERS
            rhs = 2. * real(NROUNDS) * cmplx(it, -it)
            if( readers(it)%b_work(0,0,0) /= rhs .or. readers(it)%acc_work(0,0,0) /= 2. * real(rhs) ) nwrong = nwrong + 1
            call del_file(fnames(it))
            call readers(it)%kill
        enddo
        call assert_int(0, nwrong, 'readers at once sum every contribution of their own artifacts')
        call source%kill
        deallocate(source, readers)
    end subroutine test_raw_readers_at_once

    ! a smaller lattice's raw artifact added with a weight (constant field of view) lands on its rows 0 to lims3(1,2) - 1
    ! of the larger lattice word for word, and its mate, which the larger lattice does not read, on no row a reader
    ! takes. Planted control: that mate added to the larger lattice's mate row differs
    subroutine test_raw_nested_mate()
        integer,              parameter   :: BOX_SMALL = 16, BOX_LARGE = 32
        character(len=*),     parameter   :: PROVENANCE = 'reconstructor_tester'
        real,                 parameter   :: WEIGHT     = 0.75
        class(reconstructor), allocatable :: small, large
        complex,              allocatable :: bs(:,:,:), be(:,:,:)
        real,                 allocatable :: ds(:,:,:), de(:,:,:), re(:,:,:), im(:,:,:)
        type(string) :: fname
        integer      :: ns, cnt, kl, kh, ml, mh
        allocate(small, large)
        call small%new(BOX_SMALL, TW_SMPD * real(BOX_LARGE) / real(BOX_SMALL))
        call small%begin_reduction
        ns = small%lims3(1,2)
        kl = small%lims3(2,1)
        kh = small%lims3(2,2)
        ml = small%lims3(3,1)
        mh = small%lims3(3,2)
        allocate(re(0:ns,kl:kh,ml:mh), im(0:ns,kl:kh,ml:mh))
        call random_number(re)
        call random_number(im)
        small%b_work(0:ns,:,:)   = cmplx(re - 0.5, im - 0.5)
        small%acc_work(0:ns,:,:) = re
        call small%get_raw_accum(bs, ds)
        fname = string('tmp_rec_raw_nested.bin')
        call small%write_raw_accum(fname, 1, 0, 1, 1, 1, PROVENANCE)
        call large%new(BOX_LARGE, TW_SMPD)
        call large%begin_reduction
        call large%add_raw_accum_weighted(fname, 1, 0, 1, 1, PROVENANCE, WEIGHT, cnt)
        call del_file(fname)
        allocate(be(large%lims3(1,1):large%lims3(1,2), large%lims3(2,1):large%lims3(2,2), large%lims3(3,1):large%lims3(3,2)),&
            &source=cmplx(0.,0.))
        allocate(de(large%lims3(1,1):large%lims3(1,2), large%lims3(2,1):large%lims3(2,2), large%lims3(3,1):large%lims3(3,2)),&
            &source=0.)
        be(0:ns-1,kl:kh,ml:mh) = be(0:ns-1,kl:kh,ml:mh) + WEIGHT * bs(0:ns-1,:,:)
        de(0:ns-1,kl:kh,ml:mh) = de(0:ns-1,kl:kh,ml:mh) + WEIGHT * ds(0:ns-1,:,:)
        call assert_true(cnt == 1 .and. differing_words(large, be, de) == 0_int64,&
            &'a smaller artifact adds into its rows of a larger lattice word for word, its mate on no row read')
        be(large%lims3(1,1),kl:kh,ml:mh) = be(large%lims3(1,1),kl:kh,ml:mh) + WEIGHT * bs(small%lims3(1,1),:,:)
        de(large%lims3(1,1),kl:kh,ml:mh) = de(large%lims3(1,1),kl:kh,ml:mh) + WEIGHT * ds(small%lims3(1,1),:,:)
        call assert_true(differing_words(large, be, de) > 0_int64,&
            &'planted control: the smaller lattice''s mate on the larger mate row differs')
        call small%kill
        call large%kill
        deallocate(small, large)
    end subroutine test_raw_nested_mate

    ! A part's record keeps the half ball that holds every deposit: at box 162 the plane point (68,44) turned onto the
    ! body diagonal deposits at (95,95,95), 164.5 from the origin, inside radius box + 3; planes in random and diagonal
    ! directions at small even boxes under c1 and d2; the Nyquist mate's row whole. Controls: radius 164; the mate left out
    subroutine test_part_half_ball()
        integer,              parameter   :: BOXES(5) = [8, 10, 12, 14, 16], NRND = 40, NDIAG = 8
        character(len=2),     parameter   :: PGRPS(2) = ['c1', 'd2']
        class(reconstructor), allocatable :: op
        integer,              allocatable :: lens(:,:)
        real,                 allocatable :: rots(:,:,:)
        character(len=200) :: msg
        real               :: q(4), d(3)
        integer(int64)     :: cap
        integer            :: ib, ipg, i, k, m, nk
        allocate(op)
        ! the regression case: the window about 93.52 along each axis reaches (95,95,95)
        allocate(rots(3,3,1))
        rots(:,:,1) = onto_direction(68, 44, [1., 1., 1.])
        call deposit_planes(op, 162, rots, 'c1', lens)
        call assert_true(op%acc_work(95,95,95) > 0. .and. lens(95,95) == 96, &
            &'box 162: the plane point (68,44) on the body diagonal deposits at (95,95,95), the end of its row')
        call assert_int(0, rows_beyond(op, lens, -1, .true.), 'box 162: every row inside the half ball of radius box + 3')
        call assert_true(rows_beyond(op, lens, 164, .true.) > 0, 'box 162, planted control: radius 164 cuts the row')
        deallocate(rots)
        ! the sweep: random directions and every body diagonal, at small even boxes
        call set_fixed_seed(TW_SEED)
        allocate(rots(3,3,NRND+NDIAG))
        do i = 1, NRND
            call random_number(q)
            q = 2. * q - 1.
            rots(:,:,i) = quaternion_rotation(q / sqrt(sum(q**2)))
        enddo
        do ib = 1, size(BOXES)
            do ipg = 1, size(PGRPS)
                do i = 1, NDIAG
                    d = [merge(1., -1., btest(i-1, 0)), merge(1., -1., btest(i-1, 1)), merge(1., -1., btest(i-1, 2))]
                    rots(:,:,NRND+i) = onto_direction(BOXES(ib) / 2, 0, d)
                enddo
                call deposit_planes(op, BOXES(ib), rots, PGRPS(ipg), lens)
                write(msg,'(a,i0,1x,a)') 'every row inside the half ball: box ', BOXES(ib), PGRPS(ipg)
                call assert_int(0, rows_beyond(op, lens, -1, .true.), trim(msg))
                ! the capacity of a slot is the half ball's rows
                cap = 0_int64
                do m = op%lims3(3,1), op%lims3(3,2)
                    do k = op%lims3(2,1), op%lims3(2,2)
                        cap = cap + int(op%deposit_row_len(k, m), int64)
                    enddo
                enddo
                nk = (op%lims3(2,2) - op%lims3(2,1) + 1) * (op%lims3(3,2) - op%lims3(3,1) + 1)
                write(msg,'(a,i0)') 'the slot holds the rows of the half ball and every row''s length: box ', BOXES(ib)
                call assert_true(all(layout_capacity(BOXES(ib)) == [cap, int(nk, int64)]), trim(msg))
            enddo
        enddo
        deallocate(rots)
        ! the Nyquist mate: the plane's lowest h on the lattice's lowest h fills row (0,0) to its last entry
        allocate(rots(3,3,1))
        rots(:,:,1) = reshape([1., 0., 0., 0., 1., 0., 0., 0., 1.], [3,3])
        call deposit_planes(op, 16, rots, 'c1', lens)
        call assert_true(op%acc_work(op%lims3(1,2),0,0) > 0. .and. lens(0,0) == op%lims3(1,2) + 1, &
            &'the Nyquist mate holds a deposit at the end of row (0,0)')
        call assert_int(0, rows_beyond(op, lens, -1, .true.), 'the mate''s rows inside the half ball')
        call assert_true(rows_beyond(op, lens, -1, .false.) > 0, 'planted control: the ball without the mate cuts them')
        deallocate(rots)
        call op%kill
        deallocate(op)
    end subroutine test_part_half_ball

    ! A part's raw contribution through the exchange, on files and in shared memory, reduces to the words that
    ! write_raw_accum's artifact reduces to under add_raw_accum, with its count, mass and weight set; the other half,
    ! without contributors, publishes no row, counts as no contributor and adds nothing
    subroutine test_part_slots()
        use simple_part_exchange, only: part_exchange, part_slot, exchange_bytes
        use simple_part_layout,   only: part_layout
        use simple_shared_memory, only: shared_memory
        integer,              parameter   :: BX         = 16
        character(len=*),     parameter   :: PROVENANCE = 'reconstructor_tester'
        real(dp),             parameter   :: MASS       = 3.25_dp
        integer(int64),       parameter   :: WSET(2)    = [7_int64, 11_int64]
        class(reconstructor), allocatable :: op, ref, red
        complex,              allocatable :: y(:,:,:), bref(:,:,:)
        real,                 allocatable :: w(:), isig2(:), dref(:,:,:)
        type(shared_memory),  pointer     :: backing
        type(part_exchange) :: exch
        type(part_layout)   :: lays(2,1)
        type(part_slot)     :: malformed
        integer, pointer :: ident(:)
        type(string)       :: fnames(2,1), art
        type(oris)         :: os
        character(len=200) :: msg
        real(dp)           :: mass_part, rt
        integer(int64)     :: wset_part(2), nbytes, ndiff
        integer            :: carrier, n
        logical            :: l_ok, l_even, l_odd
        allocate(op, ref, red)
        call make_particles(BX, .true., op, os, y, w, isig2)
        call op%begin_accum
        call op%accumulate_batch(y, TW_NP, 1)
        art = string('tmp_rec_part_artifact.bin')
        call op%write_raw_accum(art, 1, 0, 1, 1, TW_NP, PROVENANCE, mass=MASS, wset_id=WSET)
        call ref%new(BX, TW_SMPD)
        call ref%begin_reduction
        call ref%add_raw_accum(art, 1, 0, 1, 1, PROVENANCE, n)
        call ref%get_raw_accum(bref, dref)
        call del_file(art)
        lays(1,1)   = rec_part_layout(BX)
        lays(2,1)   = lays(1,1)
        fnames(1,1) = string('tmp_rec_part_even.bin')
        fnames(2,1) = string('tmp_rec_part_odd.bin')
        do carrier = 1, 2
            backing => null()
            if( carrier == 2 )then
                allocate(backing)
                call backing%new(exchange_bytes(lays), l_ok)
                call assert_true(l_ok, 'a shared backing for the slots')
            endif
            call exch%begin_pass(lays, fnames, backing)
            call op%publish_raw_part(exch, fnames(1,1), 1, 0, 1, 1, TW_NP, PROVENANCE, MASS, WSET)
            call op%publish_raw_part(exch, fnames(2,1), 1, 1, 1, 1, 0, PROVENANCE, 0._dp, WSET)
            call exch%seal()
            call red%new(BX, TW_SMPD)
            call red%begin_reduction
            call red%add_raw_part(exch, fnames(1,1), 1, 0, 1, 1, PROVENANCE, n, mass_part, wset_part, rt, nbytes)
            write(msg,'(2a)') 'a part through the exchange reduces to the artifact''s words: ', &
                &trim(merge('files ', 'shared', carrier == 1))
            ndiff = differing_words(red, bref, dref, l_artifact_rows=.true.)
            call assert_true(n == TW_NP .and. mass_part == MASS .and. all(wset_part == WSET) .and. ndiff == 0_int64, trim(msg))
            l_even = rec_part_contributes(exch, BX, 1, 0, 1, 1, fnames(1,1), l_ok)
            call assert_true(l_ok, 'a populated half has all its rows')
            l_odd  = rec_part_contributes(exch, BX, 1, 1, 1, 1, fnames(2,1), l_ok)
            call assert_true(l_ok, 'an empty half holds no rows')
            call assert_true(l_even .and. .not. l_odd, 'and only the half with particles contributes')
            call red%begin_reduction
            call red%add_raw_part(exch, fnames(2,1), 1, 1, 1, 1, PROVENANCE, n, mass_part, wset_part, rt, nbytes)
            ndiff = nonzero_words(red)
            call assert_true(n == 0 .and. mass_part == 0._dp .and. ndiff == 0_int64, 'the half without particles adds nothing')
            call red%kill
            call exch%finish_pass()
            ! A structurally complete publication can still contradict its particle count.
            call exch%begin_pass(lays, fnames, backing)
            call op%publish_raw_part(exch, fnames(1,1), 1, 0, 1, 1, 0, PROVENANCE, 0._dp, WSET)
            call exch%create_slot(1, 2, lays(2,1), fnames(2,1), malformed)
            ident => malformed%i4(RP_IDENT)
            ident = [1, 1, 1, 1, TW_NP, op%box, op%boxpd, op%padf, op%lims3]
            call malformed%set_len(RP_LENS, 0_int64)
            call malformed%set_len(RP_B, 0_int64)
            call malformed%set_len(RP_D, 0_int64)
            call malformed%publish()
            call malformed%kill()
            call exch%seal()
            l_odd = rec_part_contributes(exch, BX, 1, 1, 1, 1, fnames(2,1), l_ok)
            call assert_false(l_ok, 'a populated half without rows cannot pass as an empty state')
            call exch%finish_pass()
            l_even = file_exists(fnames(1,1))
            l_odd  = file_exists(fnames(2,1))
            call assert_false(l_even .or. l_odd, 'and leaves no file')
            if( associated(backing) )then
                call backing%kill()
                deallocate(backing)
            endif
        enddo
        call exch%kill()
        call lays(1,1)%kill
        call lays(2,1)%kill
        call op%kill
        call ref%kill
        call os%kill
        deallocate(op, ref, red)
    end subroutine test_part_slots

    ! op new at box, its particles planes of ones at rots under pgrp, accumulated whole; lens the kept row lengths
    subroutine deposit_planes( op, box, rots, pgrp, lens )
        class(reconstructor), intent(inout) :: op
        integer,              intent(in)    :: box
        real,                 intent(in)    :: rots(:,:,:)
        character(len=*),     intent(in)    :: pgrp
        integer, allocatable, intent(inout) :: lens(:,:)
        complex,         allocatable :: y(:,:,:)
        type(ctfparams), allocatable :: cps(:)
        real,            allocatable :: shifts(:,:)
        type(sym) :: se
        integer   :: n
        n = size(rots, 3)
        call op%new(box, TW_SMPD)
        allocate(cps(n))
        allocate(shifts(2,n), source=0.)
        call op%set_particles(rots, cps, shifts, .false.)
        call se%new(pgrp)
        call op%set_sym(se)
        call se%kill
        allocate(y(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2), n), source=cmplx(1.,0.))
        call op%begin_accum
        call op%accumulate_batch(y, n, 1)
        call op%apply_lattice_ops
        if( allocated(lens) ) deallocate(lens)
        allocate(lens(op%lims3(2,1):op%lims3(2,2), op%lims3(3,1):op%lims3(3,2)))
        call op%count_raw_rows(lens)
    end subroutine deposit_planes

    ! the rows of lens longer than their half ball allows: deposit_row_len's for r < 0, else radius r's; without
    ! l_mate the mate row h = lims3(1,2) taken out of it
    integer function rows_beyond( op, lens, r, l_mate ) result( n )
        class(reconstructor), intent(in) :: op
        integer,              intent(in) :: lens(op%lims3(2,1):,op%lims3(3,1):), r
        logical,              intent(in) :: l_mate
        integer :: k, m, cap, left
        n = 0
        do m = op%lims3(3,1), op%lims3(3,2)
            do k = op%lims3(2,1), op%lims3(2,2)
                if( r < 0 )then
                    cap = op%deposit_row_len(k, m)
                else
                    left = r * r - k * k - m * m
                    cap  = 0
                    if( left >= 0 ) cap = min(int(sqrt(real(left, dp))), op%lims3(1,2)) + 1
                endif
                if( .not. l_mate ) cap = min(cap, op%lims3(1,2))
                if( lens(k,m) > cap ) n = n + 1
            enddo
        enddo
    end function rows_beyond

    ! the capacities of a part's slot at box: of B (and D), of the row lengths
    function layout_capacity( box ) result( caps )
        use simple_part_layout, only: part_layout
        integer, intent(in) :: box
        integer(int64)    :: caps(2), cap, off
        type(part_layout) :: lay
        integer           :: i, id, kind
        lay  = rec_part_layout(box)
        caps = -1_int64
        do i = 1, lay%nfields()
            call lay%field(i, id, kind, cap, off)
            if( id == RP_B   ) caps(1) = cap
            if( id == RP_LENS ) caps(2) = cap
        enddo
        call lay%kill
    end function layout_capacity

    ! the rotation that turns plane point (h,k) onto the direction d
    function onto_direction( h, k, d ) result( rot )
        integer, intent(in) :: h, k
        real,    intent(in) :: d(3)
        real :: rot(3,3), u(3), e(3), p
        u = d / sqrt(sum(d**2))
        ! a unit vector across u
        e = [u(2) - u(3), u(3) - u(1), u(1) - u(2)]
        if( sum(e**2) < 1.e-6 ) e = [u(2), -u(1), 0.]
        e = e / sqrt(sum(e**2))
        p = sqrt(real(h*h + k*k))
        rot(1,:) = (real(h) * u - real(k) * e) / p
        rot(2,:) = (real(k) * u + real(h) * e) / p
        rot(3,:) = [u(2)*e(3) - u(3)*e(2), u(3)*e(1) - u(1)*e(3), u(1)*e(2) - u(2)*e(1)]
    end function onto_direction

    ! the rotation of the unit quaternion q
    function quaternion_rotation( q ) result( rot )
        real, intent(in) :: q(4)
        real :: rot(3,3)
        rot(1,:) = [1. - 2.*(q(3)**2 + q(4)**2), 2.*(q(2)*q(3) - q(1)*q(4)), 2.*(q(2)*q(4) + q(1)*q(3))]
        rot(2,:) = [2.*(q(2)*q(3) + q(1)*q(4)), 1. - 2.*(q(2)**2 + q(4)**2), 2.*(q(3)*q(4) - q(1)*q(2))]
        rot(3,:) = [2.*(q(2)*q(4) - q(1)*q(3)), 2.*(q(3)*q(4) + q(1)*q(2)), 1. - 2.*(q(2)**2 + q(3)**2)]
    end function quaternion_rotation

    ! the shell sums of D (the data scale's, the prior's, the floor's) and what end_accum forms from them (the data
    ! scale, the real-space diagonal, the ML prior, the preconditioner) are the same words at the teams of tw_teams.
    ! Planted control: the layers' sums added per block of contiguous layers (a static team of four) differ
    subroutine test_shell_statistics()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer,              parameter   :: BX = 32, NBLK = 4, CONTROL_RADIUS = 5
        integer,              parameter   :: KINDS(3)      = [DSUM_SCALE, DSUM_PRIOR, DSUM_FLOOR]
        real,                 parameter   :: SMALL_DENSITY = real(0.375_dp * spacing(1.0_dp))
        class(reconstructor), allocatable :: op
        complex,              allocatable :: y(:,:,:), b0(:,:,:)
        real,                 allocatable :: w(:), isig2(:), d0(:,:,:), fsc(:), prior1(:,:,:), precond1(:,:,:)
        real(dp),             allocatable :: s1(:), st(:), lsum(:,:)
        integer,              allocatable :: c1(:), ct(:), lcnt(:,:)
        type(oris)         :: os
        type(sym)          :: se
        character(len=200) :: msg
        real               :: dsc1, rsd1
        real(dp)           :: block_sum, grouped_sum
        integer            :: it, ik, nsh(3), s, nthr_prev, ib, m, nlay, mlo, control_shell
        logical            :: l_inv, l_same
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        allocate(op)
        call se%new('d2')
        call make_particles(BX, .true., op, os, y, w, isig2)
        call op%set_sym(se)
        call op%begin_accum
        call op%accumulate_batch(y, TW_NP, 1)
        b0 = op%b_work
        d0 = op%acc_work
        allocate(fsc(op%Rnat))
        do s = 1,op%Rnat
            fsc(s) = 1. / (1. + exp((real(s) - 0.6 * real(op%Rnat)) / 4.))
        enddo
        nsh  = [op%Rnat, min(size(fsc), op%Rnat), op%padf * op%Rnat]
        do ik = 1,size(KINDS)
            allocate(s1(0:nsh(ik)), st(0:nsh(ik)), c1(0:nsh(ik)), ct(0:nsh(ik)))
            do it = 1,size(tw_teams)
                !$ call omp_set_num_threads(tw_teams(it))
                call op%density_shell_sums(d0, KINDS(ik), nsh(ik), st, ct)
                if( it == 1 )then
                    s1 = st
                    c1 = ct
                else
                    write(msg,'(a,i0,a,i0)') 'shell sums word for word at every team: kind ', KINDS(ik), ' team ', tw_teams(it)
                    call assert_true(all(transfer(st, [0_int64]) == transfer(s1, [0_int64])) .and. all(ct == c1), trim(msg))
                endif
            enddo
            deallocate(s1, st, c1, ct)
        enddo
        ! Three voxels share radius five. The two 3/8-ULP terms vanish separately and round up together.
        op%acc_work = 0.
        op%acc_work(0,0,-CONTROL_RADIUS) = 1.
        op%acc_work(0,3,4)               = SMALL_DENSITY
        op%acc_work(0,0,CONTROL_RADIUS)  = SMALL_DENSITY
        control_shell = ceiling(real(CONTROL_RADIUS) / real(op%padf))
        mlo  = op%lims3(3,1)
        nlay = op%lims3(3,2) - mlo + 1
        allocate(s1(0:op%Rnat), c1(0:op%Rnat))
        allocate(lsum(0:op%Rnat,mlo:op%lims3(3,2)), lcnt(0:op%Rnat,mlo:op%lims3(3,2)))
        call op%density_shell_sums(op%acc_work, DSUM_SCALE, op%Rnat, s1, c1)
        call op%layer_shell_sums(op%acc_work, DSUM_SCALE, op%Rnat, lsum, lcnt, l_inv)
        grouped_sum = 0.0_dp
        do ib = 0,NBLK-1
            block_sum = 0.0_dp
            do m = mlo + (ib * nlay) / NBLK, mlo + ((ib + 1) * nlay) / NBLK - 1
                block_sum = block_sum + lsum(control_shell,m)
            enddo
            grouped_sum = grouped_sum + block_sum
        enddo
        call assert_true(.not. l_inv .and. s1(control_shell) == 1.0_dp .and. grouped_sum == 1.0_dp + spacing(1.0_dp), &
            &'planted control: grouping layers by thread adds one ULP to the shell sum')
        ! the statistics end_accum forms from the same raw B and D
        do it = 1,size(tw_teams)
            !$ call omp_set_num_threads(tw_teams(it))
            call op%begin_reduction
            op%b_work   = b0
            op%acc_work = d0
            call op%set_ml_prior(fsc, 1.0, 100.)
            call op%end_accum(.true.)
            if( it == 1 )then
                dsc1     = op%data_scale
                rsd1     = op%realspace_diag
                prior1   = op%ml_prior
                precond1 = op%precond
            else
                l_same = transfer(op%data_scale, 0_int32) == transfer(dsc1, 0_int32) .and.&
                    &transfer(op%realspace_diag, 0_int32) == transfer(rsd1, 0_int32)
                l_same = l_same .and. all(transfer(op%ml_prior, [0_int32]) == transfer(prior1, [0_int32]))
                l_same = l_same .and. all(transfer(op%precond, [0_int32]) == transfer(precond1, [0_int32]))
                write(msg,'(a,i0)') 'data scale, real-space diagonal, prior and preconditioner word for word: team ',&
                    &tw_teams(it)
                call assert_true(l_same, trim(msg))
            endif
        enddo
        !$ call omp_set_num_threads(nthr_prev)
        call op%kill
        call os%kill
        call se%kill
        deallocate(op)
    end subroutine test_shell_statistics

    ! ---- helpers ----

    ! TW_NP particles at box bx, prepared on op: random orientations, shifts and defocus, one weight each (one of
    ! them zero), a noise spectrum, random planes on the operator's limits
    subroutine make_particles( bx, l_ctf, op, os, y, w, isig2 )
        integer,              intent(in)    :: bx
        logical,              intent(in)    :: l_ctf
        class(reconstructor), intent(inout) :: op
        type(oris),           intent(inout) :: os
        complex, allocatable, intent(out)   :: y(:,:,:)
        real,    allocatable, intent(out)   :: w(:), isig2(:)
        real, allocatable :: re(:,:), im(:,:)
        type(ori)       :: o
        type(ctfparams) :: cp
        real            :: r(6)
        integer         :: i, s
        call set_fixed_seed(TW_SEED + bx)
        call op%new(bx, TW_SMPD)
        allocate(y(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2), TW_NP))
        allocate(re(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2)))
        allocate(im(op%lims2(1,1):op%lims2(1,2), op%lims2(2,1):op%lims2(2,2)))
        allocate(w(TW_NP), isig2(0:op%lims2(1,2)))
        call os%new(TW_NP, .true.)
        call o%new(.true.)
        cp%smpd  = TW_SMPD
        cp%kv    = 300.
        cp%cs    = 2.7
        cp%fraca = 0.1
        do i = 1,TW_NP
            call random_number(r)
            call o%set_euler([360. * r(1), rad2deg(acos(2. * r(2) - 1.)), 360. * r(3)])
            cp%dfx    = 0.8 + 2. * r(4)
            cp%dfy    = cp%dfx + 0.2 * r(5)
            cp%angast = 180. * r(6)
            call o%set_ctfvars(cp)
            call random_number(r(1:2))
            call o%set_shift(4. * r(1:2) - 2.)
            call os%set_ori(i, o)
            call random_number(re)
            call random_number(im)
            y(:,:,i) = cmplx(re - 0.5, im - 0.5)
        enddo
        call random_number(w)
        w = w + 0.5
        w(TW_ZERO) = 0.
        do s = 0,op%lims2(1,2)
            isig2(s) = 1. / (1. + 0.15 * real(s))
        enddo
        call op%prep_particles(os, use_ctf=l_ctf, inv_sig2=isig2, weights=w)
        call o%kill
        deallocate(re, im)
    end subroutine make_particles

    ! particle i's rotation where rounding decides a window's layer or range: in row h a layer threshold of the third index
    ! or a range threshold of the second far from the centre with a tiny slope (an in-plane angle of 180 degrees in
    ! single precision gives one; columns of norm at most one keep every point on the lattice), or axis-aligned
    function rounding_rotation( op, i ) result( rot )
        class(reconstructor), intent(in) :: op
        integer,              intent(in) :: i
        real    :: rot(3,3)
        integer :: h, lo
        lo  = op%wlims(1)
        h   = 12 + mod(i, 4)
        rot = reshape([0.2, 0.9, 0.1, 0.1, 0.3, 0.9, 0., 0., 0.4], [3,3])
        select case(mod(i, 4))
            case(0)
                ! a layer threshold of the third index (nint at a layer's lower edge) in row h
                rot(1,3) = (real(lo + 3 * (14 + mod(i, 4)) + op%iwinsz) - 0.5) / real(op%padf * h)
                rot(2,3) = 1.e-7 * real(1 + mod(i, 3))
            case(1)
                rot(1,3) = (real(lo + 3 * (16 + mod(i, 3)) + op%iwinsz) - 0.5) / real(op%padf * h)
                rot(2,3) = -8.742278e-8
            case(2)
                ! a range threshold of the second index in row h
                rot(1,2) = (real(lo + 24 + i) - 0.5) / real(op%padf * h)
                rot(2,2) = 1.e-7
                rot(1,3) = 0.3
                rot(2,3) = 0.2
            case DEFAULT
                ! axis-aligned: no slope along either index
                rot = 0.
                rot(1,1) = 1.
                rot(2,2) = 1.
                rot(3,3) = 1.
                if( mod(i, 8) == 3 )then
                    rot = 0.
                    rot(3,1) = 1.
                    rot(1,2) = 1.
                    rot(2,3) = 1.
                endif
        end select
    end function rounding_rotation

    ! particles ifrom to ifrom + nb - 1 accumulated serially on the full lattice in the walk's order (rows, then samples
    ! ascending, wrapping windows in place). Controls: l_base_order, the base's three passes (even slabs, odd slabs,
    ! wrapping windows); l_drop_low_mate, the lowest-h tap of each window starting at or below it at weight zero
    subroutine accumulate_fullrow( op, y, nb, ifrom, bfull, dfull, l_base_order, l_drop_low_mate )
        class(reconstructor), intent(inout) :: op
        complex,              intent(in)    :: y(:,:,:)
        integer,              intent(in)    :: nb, ifrom
        complex, allocatable, intent(out)   :: bfull(:,:,:)
        real,    allocatable, intent(out)   :: dfull(:,:,:)
        logical, optional,    intent(in)    :: l_base_order, l_drop_low_mate
        real, allocatable :: pv(:,:,:)
        real    :: loc(3), w(op%wdim,op%wdim,op%wdim), rot(3,3)
        integer :: ib, i, g, ipass, npass, h, k, i0(3)
        logical :: l_base, l_drop, l_wrap
        l_base = .false.
        if( present(l_base_order) ) l_base = l_base_order
        l_drop = .false.
        if( present(l_drop_low_mate) ) l_drop = l_drop_low_mate
        npass = 1
        if( l_base ) npass = 3
        allocate(pv(3, op%lims2(2,1):op%lims2(2,2), op%lims2(1,1):op%lims2(1,2)))
        allocate(bfull(op%lims3(1,1):op%lims3(1,2), op%lims3(2,1):op%lims3(2,2), op%lims3(3,1):op%lims3(3,2)),&
            &source=cmplx(0.,0.))
        allocate(dfull(op%lims3(1,1):op%lims3(1,2), op%lims3(2,1):op%lims3(2,2), op%lims3(3,1):op%lims3(3,2)),&
            &source=0.)
        do ib = 1,nb
            i = ifrom + ib - 1
            call op%plane_values(i, y(:,:,ib), pv)
            do g = 1,op%ncos
                rot = matmul(op%rotmats(:,:,i), op%cosets(:,:,g))
                do ipass = 0,npass-1
                    do h = op%lims2(1,1),op%lims2(1,2)
                        do k = op%lims2(2,1),op%lims2(2,2)
                            if( h*h + k*k > op%sqlp ) cycle
                            if( pv(3,k,h) == 0. .and. pv(1,k,h) == 0. .and. pv(2,k,h) == 0. ) cycle
                            loc    = plane_loc(op, h, k, rot, 0.)
                            i0     = nint(loc) - op%iwinsz
                            l_wrap = win_wraps(op, i0)
                            if( l_base )then
                                ! passes 0 and 1: the windows of even and of odd slabs; pass 2: the wrapping windows
                                if( (ipass == 2) .neqv. l_wrap ) cycle
                                if( .not. l_wrap .and. mod((i0(3) - op%wlims(1)) / op%wdim, 2) /= ipass ) cycle
                            endif
                            if( win_below_fold(op, i0) ) cycle
                            call op%kbwin%apod_mat_3d_fast(loc, op%iwinsz, op%wdim, w)
                            if( l_drop .and. i0(1) <= op%wlims(1) ) w(op%wlims(1) - i0(1) + 1,:,:) = 0.
                            if( l_wrap )then
                                call scatter_window_pair(op, i0, w, op%padsc * cmplx(pv(1,k,h), pv(2,k,h)), pv(3,k,h),&
                                    &bfull, dfull)
                            else
                                call scatter_window_pair_nowrap(op, i0, w, op%padsc * cmplx(pv(1,k,h), pv(2,k,h)),&
                                    &pv(3,k,h), bfull, dfull)
                            endif
                        enddo
                    enddo
                enddo
            enddo
        enddo
        deallocate(pv)
    end subroutine accumulate_fullrow

    ! nr ranges of n layers from lo, of equal thickness to a layer, and one past the last
    function equal_ranges( lo, n, nr ) result( bounds )
        integer, intent(in) :: lo, n, nr
        integer, allocatable :: bounds(:)
        integer :: i
        allocate(bounds(nr+1))
        do i = 1,nr+1
            bounds(i) = lo + ((i - 1) * n) / nr
        enddo
    end function equal_ranges

    ! the walk's two ranges [wlims(1), b - 1] and [b, wlims(2)] along idx, called one by one on op's zeroed
    ! accumulators (l_gap: the second from b + 1, layer b left out); the words that differ from bref and dref
    integer(int64) function walk_gapped( op, y, idx, b, l_gap, bref, dref ) result( nd )
        class(reconstructor), intent(inout) :: op
        complex,              intent(in)    :: y(:,:,:)
        integer,              intent(in)    :: idx, b
        logical,              intent(in)    :: l_gap
        complex,              intent(in)    :: bref(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):)
        real,                 intent(in)    :: dref(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):)
        complex, allocatable :: bacc(:,:,:)
        real,    allocatable :: dacc(:,:,:), pv(:,:,:,:)
        integer :: nb, b2
        nb = size(y,3)
        allocate(pv(3, op%lims2(2,1):op%lims2(2,2), op%lims2(1,1):op%lims2(1,2), nb))
        call op%begin_accum
        call op%prepare_chunk(y, nb, 1, pv)
        call move_alloc(op%b_work, bacc)
        call move_alloc(op%acc_work, dacc)
        b2 = b
        if( l_gap ) b2 = b + 1
        call op%walk_range(nb, 1, pv, idx, op%wlims(1), b - 1, bacc, dacc)
        call op%walk_range(nb, 1, pv, idx, b2, op%wlims(2), bacc, dacc)
        call move_alloc(bacc, op%b_work)
        call move_alloc(dacc, op%acc_work)
        nd = differing_words(op, bref, dref)
        deallocate(pv)
    end function walk_gapped

    ! the samples of op's particles whose window reaches the layers [lo, hi] along idx only by wrapping and whose k lies
    ! outside the range's k-interval: an end range takes them from the rows' rim (walk_range)
    integer function rim_only_windows( op, idx, lo, hi ) result( n )
        class(reconstructor), intent(in) :: op
        integer,              intent(in) :: idx, lo, hi
        real    :: loc(3), rot(3,3)
        integer :: i, g, h, k, i0(3), klo, khi, d, j
        logical :: l_reach
        n = 0
        do i = 1,op%nptcls
            do g = 1,op%ncos
                rot = matmul(op%rotmats(:,:,i), op%cosets(:,:,g))
                do h = op%lims2(1,1),op%lims2(1,2)
                    call range_k_interval(op, h, rot, idx, lo, hi, klo, khi)
                    do k = op%lims2(2,1),op%lims2(2,2)
                        if( h*h + k*k > op%sqlp ) cycle
                        if( k >= klo .and. k <= khi ) cycle
                        loc = plane_loc(op, h, k, rot, 0.)
                        i0  = nint(loc) - op%iwinsz
                        if( win_below_fold(op, i0) ) cycle
                        if( .not. win_wraps(op, i0) ) cycle
                        l_reach = .false.
                        do d = 0,op%wdim-1
                            j = op%wrap(i0(idx) + d)
                            if( j >= lo .and. j <= hi ) l_reach = .true.
                        enddo
                        if( l_reach ) n = n + 1
                    enddo
                enddo
            enddo
        enddo
    end function rim_only_windows

    ! the words of op's open accumulators that differ from b and d (both on the full lattice lims3), over the rows
    ! the half accumulator keeps: hlims(1) to lims3(1,2) - 1 and the mate at lims3(1,1); l_artifact_rows leaves out
    ! the margin rows below h = 0, which a raw artifact does not carry
    integer(int64) function differing_words( op, b, d, l_artifact_rows ) result( nd )
        class(reconstructor), intent(in) :: op
        complex,              intent(in) :: b(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):)
        real,                 intent(in) :: d(op%lims3(1,1):,op%lims3(2,1):,op%lims3(3,1):)
        logical, optional,    intent(in) :: l_artifact_rows
        complex, allocatable :: bo(:,:,:)
        real,    allocatable :: dd(:,:,:)
        integer :: m, hl, hm, hn
        call op%get_raw_accum(bo, dd)
        hl = op%hlims(1)
        if( present(l_artifact_rows) )then
            if( l_artifact_rows ) hl = 0
        endif
        hm = op%lims3(1,2) - 1
        hn = op%lims3(1,1)
        nd = 0_int64
        do m = op%lims3(3,1),op%lims3(3,2)
            nd = nd + count(transfer(bo(hl:hm,:,m), [0_int32]) /= transfer(b(hl:hm,:,m), [0_int32]), kind=int64)
            nd = nd + count(transfer(dd(hl:hm,:,m), [0_int32]) /= transfer(d(hl:hm,:,m), [0_int32]), kind=int64)
            nd = nd + count(transfer(bo(hn,:,m), [0_int32]) /= transfer(b(hn,:,m), [0_int32]), kind=int64)
            nd = nd + count(transfer(dd(hn,:,m), [0_int32]) /= transfer(d(hn,:,m), [0_int32]), kind=int64)
        enddo
    end function differing_words

    ! the words of op's open accumulators that are not the zero word
    integer(int64) function nonzero_words( op ) result( nz )
        class(reconstructor), intent(in) :: op
        integer :: k
        nz = 0_int64
        do k = op%lims3(3,1),op%lims3(3,2)
            nz = nz + count(transfer(op%b_work(:,:,k), [0_int32]) /= 0_int32, kind=int64)
            nz = nz + count(transfer(op%acc_work(:,:,k), [0_int32]) /= 0_int32, kind=int64)
        enddo
    end function nonzero_words

    ! the whole-window deposits of the reference accumulation

    ! B and D through one wrapped KB-window traversal
    pure subroutine scatter_window_pair( self, i0, w, bval, dval, bacc, dacc )
        class(rec_lattice), intent(in)    :: self
        integer,            intent(in)    :: i0(3)
        real,               intent(in)    :: w(self%wdim,self%wdim,self%wdim), dval
        complex,            intent(in)    :: bval
        complex,            intent(inout) :: bacc(self%lims3(1,1):self%lims3(1,2),&
                                                                  &self%lims3(2,1):self%lims3(2,2),&
                                                                  &self%lims3(3,1):self%lims3(3,2))
        real,               intent(inout) :: dacc(self%lims3(1,1):self%lims3(1,2),&
                                                                     &self%lims3(2,1):self%lims3(2,2),&
                                                                     &self%lims3(3,1):self%lims3(3,2))
        integer :: di, dj, dk, hh, kk, mm
        do dk = 1, self%wdim
            mm = self%wrap(i0(3)+dk-1)
            do dj = 1, self%wdim
                kk = self%wrap(i0(2)+dj-1)
                do di = 1, self%wdim
                    hh = self%wrap(i0(1)+di-1)
                    bacc(hh,kk,mm) = bacc(hh,kk,mm) + w(di,dj,dk) * bval
                    dacc(hh,kk,mm) = dacc(hh,kk,mm) + w(di,dj,dk) * dval
                end do
            end do
        end do
    end subroutine scatter_window_pair

    ! B and D through one non-wrapping, contiguous KB-window traversal
    pure subroutine scatter_window_pair_nowrap( self, i0, w, bval, dval, bacc, dacc )
        class(rec_lattice), intent(in)    :: self
        integer,            intent(in)    :: i0(3)
        real,               intent(in)    :: w(self%wdim,self%wdim,self%wdim), dval
        complex,            intent(in)    :: bval
        complex,            intent(inout) :: bacc(self%lims3(1,1):self%lims3(1,2),&
                                                                  &self%lims3(2,1):self%lims3(2,2),&
                                                                  &self%lims3(3,1):self%lims3(3,2))
        real,               intent(inout) :: dacc(self%lims3(1,1):self%lims3(1,2),&
                                                                     &self%lims3(2,1):self%lims3(2,2),&
                                                                     &self%lims3(3,1):self%lims3(3,2))
        integer :: di, dj, dk, h0, kk, mm
        h0 = i0(1)
        do dk = 1, self%wdim
            mm = i0(3) + dk - 1
            do dj = 1, self%wdim
                kk = i0(2) + dj - 1
                do di = 1, self%wdim
                    bacc(h0+di-1,kk,mm) = bacc(h0+di-1,kk,mm) + w(di,dj,dk) * bval
                    dacc(h0+di-1,kk,mm) = dacc(h0+di-1,kk,mm) + w(di,dj,dk) * dval
                end do
            end do
        end do
    end subroutine scatter_window_pair_nowrap

end submodule simple_reconstructor_tester
