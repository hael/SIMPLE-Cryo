!@descr: unit tests of the 3D matcher's pass (strategy3D_matcher): a pass never started, and what a pass does by its mode
! The flags expected of each mode are written out beside it from the modes' contracts, not taken from the code.
submodule (simple_strategy3D_matcher) simple_strategy3D_matcher_tester
use simple_test_utils, only: assert_true, assert_false
implicit none

integer, parameter :: BOX = 64, BOX_CROP = 32

contains

    module subroutine run_all_strategy3D_matcher_tests()
        write(*,'(A)') '**** running all refine3D pass tests ****'
        call test_never_started()
        call test_control_by_mode()
    end subroutine run_all_strategy3D_matcher_tests

    ! a pass that was never started holds nothing of the caller's, and its kill, twice, leaves it so
    subroutine test_never_started()
        class(strategy3D_matcher), allocatable, target :: pass
        integer :: i
        write(*,'(A)') 'test_never_started'
        allocate(pass)
        do i = 1, 2
            call pass%kill
            call assert_false(associated(pass%params) .or. associated(pass%build) .or. associated(pass%cline), &
                &'kill lets the caller''s params, build and cline go')
            call assert_false(allocated(pass%pinds), 'kill leaves no sample')
            call assert_false(allocated(pass%eulprob_obj_part), 'a pass not started holds no table')
        enddo
        deallocate(pass)
    end subroutine test_never_started

    ! What a pass does follows its mode: a residual-only sigma pass writes no orientations and no partial
    ! reconstructions, an evaluation no partial reconstructions; the probabilistic modes run the pipeline; residuals
    ! are emitted under the Euclidean objective or on request; a cropped polar pass that reconstructs keeps records
    subroutine test_control_by_mode()
        class(strategy3D_matcher), allocatable, target :: pass
        class(parameters),         allocatable, target :: params
        write(*,'(A)') 'test_control_by_mode'
        allocate(pass, params)
        select type( params )
            type is( parameters )
                pass%params => params
        end select
        params%oritype           = 'ptcl3D'
        params%box               = BOX
        params%box_crop          = BOX_CROP
        params%cc_objfun         = OBJFUN_EUCLID
        params%cc_emit_sigma     = 'no'
        params%l_prob_align_mode = .false.
        params%l_cart_refine     = .false.
        pass%l_write_partial_recs = .true.
        ! the classic climb, cropped, reconstructing
        params%refine = 'shc'
        call pass%init_ctrl
        call assert_true(pass%ctrl%do_write_oris .and. pass%ctrl%do_write_partial_recs, &
            &'a searching pass writes its orientations and, when asked, its partial reconstructions')
        call assert_true(pass%ctrl%do_emit_sigma, 'the Euclidean objective emits residuals')
        call assert_true(pass%ctrl%do_buffer_records, 'a cropped polar pass that reconstructs keeps its records')
        call assert_false(pass%ctrl%do_sigma_mode .or. pass%ctrl%do_prob_align .or. pass%ctrl%do_pipeline, &
            &'the classic climb is no sigma pass and runs no pipeline')
        ! at the native box nothing is kept; neither when no reconstruction is asked for
        params%box_crop = BOX
        call pass%init_ctrl
        call assert_false(pass%ctrl%do_buffer_records, 'a pass at the native box keeps no records')
        params%box_crop = BOX_CROP
        pass%l_write_partial_recs = .false.
        call pass%init_ctrl
        call assert_false(pass%ctrl%do_write_partial_recs .or. pass%ctrl%do_buffer_records, &
            &'a pass not asked to reconstruct writes no partial reconstructions and keeps no records')
        pass%l_write_partial_recs = .true.
        ! a Cartesian pass prepares no polar records
        params%l_cart_refine = .true.
        call pass%init_ctrl
        call assert_false(pass%ctrl%do_buffer_records, 'a Cartesian pass keeps no polar records')
        params%l_cart_refine = .false.
        ! a residual-only pass
        params%refine = 'sigma'
        call pass%init_ctrl
        call assert_true(pass%ctrl%do_sigma_mode, 'refine=sigma is the residual-only pass')
        call assert_false(pass%ctrl%do_write_oris .or. pass%ctrl%do_write_partial_recs .or. pass%ctrl%do_buffer_records, &
            &'a residual-only pass writes no orientations and no partial reconstructions')
        ! an evaluation
        params%refine = 'eval'
        call pass%init_ctrl
        call assert_true(pass%ctrl%do_write_oris, 'an evaluation writes its orientations')
        call assert_false(pass%ctrl%do_write_partial_recs, 'an evaluation writes no partial reconstructions')
        ! the probabilistic modes
        params%refine            = 'prob'
        params%l_prob_align_mode = .true.
        call pass%init_ctrl
        call assert_true(pass%ctrl%do_prob_align .and. pass%ctrl%do_pipeline, 'a probabilistic pass runs the batch pipeline')
        params%l_prob_align_mode = .false.
        ! the correlation objective emits residuals on request alone
        params%refine    = 'shc'
        params%cc_objfun = OBJFUN_CC
        call pass%init_ctrl
        call assert_false(pass%ctrl%do_emit_sigma, 'the correlation objective emits no residuals')
        params%cc_emit_sigma = 'yes'
        call pass%init_ctrl
        call assert_true(pass%ctrl%do_emit_sigma, 'the correlation objective emits residuals when asked')
        call pass%kill
        call assert_false(associated(pass%params), 'kill lets the borrowed parameters go')
        deallocate(pass, params)
    end subroutine test_control_by_mode

end submodule simple_strategy3D_matcher_tester
