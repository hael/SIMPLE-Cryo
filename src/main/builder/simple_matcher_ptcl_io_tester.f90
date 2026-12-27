!@descr: the particle batch size against the bytes prepimgbatch allocates, and when a resident lane gives its kept spectra back
submodule (simple_matcher_ptcl_io) simple_matcher_ptcl_io_tester
use simple_test_utils, only: assert_true, assert_false, assert_int
implicit none

contains

    module subroutine run_all_matcher_ptcl_io_tests()
        write(*,'(A)') '**** running all matcher particle io tests ****'
        call test_imgbatch_bytes
        call test_spectra_between_runs
    end subroutine run_all_matcher_ptcl_io_tests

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
