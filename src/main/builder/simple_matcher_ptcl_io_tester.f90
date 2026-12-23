!@descr: the particle batch size against the bytes prepimgbatch allocates
submodule (simple_matcher_ptcl_io) simple_matcher_ptcl_io_tester
use simple_test_utils, only: assert_true
implicit none

contains

    module subroutine run_all_matcher_ptcl_io_tests()
        write(*,'(A)') '**** running all matcher particle io tests ****'
        call test_imgbatch_bytes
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

end submodule simple_matcher_ptcl_io_tester
