!@descr: the particle batch size against the bytes prepimgbatch allocates, a particle buffer filled in part, and when a resident lane gives its kept spectra back
submodule (simple_matcher_ptcl_io) simple_matcher_ptcl_io_tester
use simple_test_utils, only: assert_true, assert_false, assert_int, enter_fixture, leave_fixture, tests_failed
implicit none

contains

    module subroutine run_all_matcher_ptcl_io_tests()
        write(*,'(A)') '**** running all matcher particle io tests ****'
        call test_imgbatch_bytes
        call test_buffer_in_part
        call test_spectra_between_runs
    end subroutine run_all_matcher_ptcl_io_tests

    ! A buffer whose budget holds the first six of ten particles: the batches inside it are copied from it, a batch
    ! with a particle outside it is read from the stack, and every image is the stack's; a budget of all ten fills it,
    ! one below a particle's leaves it empty
    subroutine test_buffer_in_part()
        use simple_type_defs, only: ctfparams, CTFFLAG_NO
        integer,           parameter   :: BOX = 32, N = 10, NHELD = 6, NB = 3
        class(parameters), allocatable :: params
        class(builder),    allocatable :: build
        type(ptcl_read_session) :: reads
        type(ctfparams)         :: ctf
        type(image)             :: img
        type(string)            :: cwd_saved, root
        real, allocatable :: pix(:,:,:)
        integer(int64) :: nbuffered
        integer        :: pinds(N), i, k, status, nfail0
        logical        :: l_same
        write(*,'(A)') 'test_buffer_in_part'
        nfail0 = tests_failed
        call assert_int(N, pass_buffer_fit(BOX, N, N, pass_buffer_need_bytes(BOX, N, N)), 'a budget of the buffer''s size holds its particles')
        call assert_int(N - 1, pass_buffer_fit(BOX, N, N, pass_buffer_need_bytes(BOX, N, N) - 1_int64), 'one byte less holds one fewer')
        call assert_int(0, pass_buffer_fit(BOX, N, N, pass_buffer_need_bytes(BOX, 1, N) - 1_int64), 'a budget below one particle holds none')
        call assert_int(0, pass_buffer_fit(BOX, N, N, 1_int64), 'nor does one below the slot table')
        call enter_fixture('ptcl_buffer_in_part', cwd_saved, root)
        ! image i holds the value i in every pixel
        call img%new([BOX,BOX,1], 1.)
        do i = 1, N
            img = real(i)
            call img%write(string('ptcls.mrcs'), i)
        end do
        call img%kill
        allocate(params, build)
        params%box     = BOX
        params%smpd    = 1.
        params%oritype = 'ptcl3D'
        ctf%ctfflag    = CTFFLAG_NO
        ctf%smpd       = 1.
        call build%spproj%add_stk(string('ptcls.mrcs'), ctf)
        call prepimgbatch(params, build, NB, box=BOX, smpd=1.)
        pinds = [(i, i = 1, N)]
        call reads%new(params)
        status = fill_pass_buffer(params, build, reads, N, pinds, pass_buffer_need_bytes(BOX, NHELD, N))
        call assert_int(BUFFER_PART, status, 'a budget of six particles fills the buffer in part')
        nbuffered = read_totals%nbuffered
        call reads%read(params, build, N, pinds, [NHELD, NHELD + 1])
        call assert_true(read_totals%nbuffered == nbuffered, 'a batch that reaches beyond the first six is read from the stack')
        l_same    = .true.
        do i = 1, N, NB
            call reads%read(params, build, N, pinds, [i, min(N, i + NB - 1)])
            do k = i, min(N, i + NB - 1)
                pix = build%imgbatch(k - i + 1)%get_rmat()
                if( any(pix(1:BOX,1:BOX,1) /= real(k)) ) l_same = .false.
            end do
        end do
        call assert_true(l_same, 'every batch is the stack''s images, from the buffer or from the stack')
        call assert_true(read_totals%nbuffered - nbuffered == int(NHELD, int64), 'the two batches inside the buffer are copied from it')
        status = fill_pass_buffer(params, build, reads, N, pinds, pass_buffer_need_bytes(BOX, N, N))
        call assert_int(BUFFER_FILLED, status, 'a budget of the ten fills it')
        nbuffered = read_totals%nbuffered
        call reads%read(params, build, N, pinds, [N - NB + 1, N])
        call assert_true(read_totals%nbuffered - nbuffered == int(NB, int64), 'and its last batch is copied from it')
        status = fill_pass_buffer(params, build, reads, N, pinds, pass_buffer_need_bytes(BOX, 1, N) - 1_int64)
        call assert_int(BUFFER_OVER_BUDGET, status, 'a budget below one particle leaves it empty')
        nbuffered = read_totals%nbuffered
        call reads%read(params, build, N, pinds, [1, NB])
        call assert_true(read_totals%nbuffered == nbuffered, 'and its first batch is read from the stack')
        call release_pass_buffer
        call reads%kill
        call killimgbatch(build)
        call build%spproj%kill
        deallocate(params, build)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_buffer_in_part

    ! imgbatch_bytes is the image buffers prepimgbatch allocates, at two boxes and batch sizes
    subroutine test_imgbatch_bytes()
        integer,           parameter   :: BOXES(2) = [32, 48], NIMGS(2) = [3, 5]
        class(parameters), allocatable :: params
        class(builder),    allocatable :: build
        integer(int64) :: held
        integer        :: ib, i
        write(*,'(A)') 'test_imgbatch_bytes'
        allocate(params, build)
        do ib = 1, size(BOXES)
            call prepimgbatch(params, build, NIMGS(ib), box=BOXES(ib), smpd=1.)
            held = 0_int64
            do i = 1, size(build%imgbatch)
                held = held + 8_int64 * product(int(build%imgbatch(i)%get_array_shape(), int64))
            end do
            call assert_true(held == imgbatch_bytes(BOXES(ib), NIMGS(ib)), 'imgbatch_bytes is the batch prepimgbatch allocates')
            call killimgbatch(build)
        end do
        deallocate(params, build)
    end subroutine test_imgbatch_bytes

    ! The kept spectra outlive a run of the lane's master for a matcher's next one, and go where the next run is another
    ! program's or has no part for the lane; inside a run another program's part leaves them
    subroutine test_spectra_between_runs()
        write(*,'(A)') 'test_spectra_between_runs'
        call wake_kept_spectra(.true.)
        call keep_one
        call rest_kept_spectra
        call assert_true(pass_spectra%exists(), 'the end of a run of refine2D leaves the spectra')
        call wake_kept_spectra(.true.)
        call assert_true(pass_spectra%exists(), 'a part of the next one finds them')
        call wake_kept_spectra(.false.)
        call assert_true(pass_spectra%exists(), 'and so does its next pass after another program''s part')
        call rest_kept_spectra
        call assert_true(pass_spectra%exists(), 'a run with a part of refine2D is one of refine2D')
        call wake_kept_spectra(.false.)
        call assert_false(pass_spectra%exists(), 'a run of another program gives them back')
        call keep_one
        call rest_kept_spectra
        call assert_false(pass_spectra%exists(), 'and the end of such a run its own')
        call wake_kept_spectra(.true.)
        call keep_one
        call rest_kept_spectra
        call rest_kept_spectra
        call assert_false(pass_spectra%exists(), 'a lane without a part in a run gives them back')
        call wake_kept_spectra(.true.)
        call drop_kept_spectra

    contains

        ! a store of one particle whose spectrum is there
        subroutine keep_one()
            use simple_ptcl_spectra, only: SPECTRA_OK
            type(ptcl_spectra_key) :: key
            type(string)           :: names(1)
            complex                :: plane(3,4,1)
            integer                :: status
            key%box      = 8
            key%box_crop = 4
            key%l_device = .true.
            names(1)     = 'no_such_stack.mrcs'
            call pass_spectra%begin(key, [1], [1], [1], [.false.], names, huge(1_int64), status)
            call assert_int(SPECTRA_OK, status, 'the store takes one particle')
            plane = (1.,0.)
            call pass_spectra%put_planes([1], plane)
            call assert_true(pass_spectra%has(1), 'and has it')
            call names(1)%kill
        end subroutine keep_one

    end subroutine test_spectra_between_runs

end submodule simple_matcher_ptcl_io_tester
