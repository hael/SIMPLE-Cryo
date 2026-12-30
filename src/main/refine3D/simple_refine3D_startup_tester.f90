!@descr: startup handoff and first-update sampling contract
submodule (simple_refine3D_startup) simple_refine3D_startup_tester
implicit none

contains

    module subroutine run_all_refine3D_startup_tests()
        use simple_cmdline,    only: cmdline
        use simple_parameters, only: parameters
        use simple_test_utils, only: assert_true, assert_false, assert_real, assert_int
        class(cmdline),    allocatable :: cline
        class(parameters), allocatable :: params
        type(refine3D_startup) :: producer, consumer
        integer                :: mode
        logical                :: full_update
        allocate(cline, params)
        params%startit = 3
        params%which_iter = 3
        params%maxits = 12
        do mode = STARTUP_ORDINARY, STARTUP_SEED_CHAIN
            params%update_frac = 0.25
            params%l_update_frac = .true.
            params%l_trail_rec = .true.
            call cline%set('update_frac', 0.25)
            call producer%new(mode)
            call producer%write_cline(cline)
            call consumer%read_cline(cline)
            call assert_false(cline%defined('trail_seed'), 'startup handoff is consumed at command entry')
            call assert_true(consumer%preserves_history() .eqv. (mode == STARTUP_REUSE_CHAIN), &
                &'only a reused chain preserves the previous update history')
            full_update = consumer%begin_iteration(params, cline)
            call assert_true(full_update .eqv. (mode == STARTUP_SEED_CHAIN), &
                &'only a missing chain requires a full first update')
            if( mode == STARTUP_SEED_CHAIN )then
                call assert_real(1., params%update_frac, 0., 'seed iteration updates every active row')
                call assert_real(1., cline%get_rarg('update_frac'), 0., 'seed command uses the full sample')
                call assert_false(params%l_update_frac, 'seed iteration disables fractional matching')
                call assert_false(params%l_trail_rec, 'seed iteration does not blend a previous chain')
                call assert_true(cline%defined('trail_seed'), 'seed iteration asks reconstruction to publish its chain')
            else
                call assert_real(0.25, params%update_frac, 0., 'ordinary/reuse iteration keeps the requested sample')
                call assert_true(params%l_update_frac, 'ordinary/reuse iteration remains fractional')
                call assert_true(params%l_trail_rec, 'ordinary/reuse iteration retains trailing reconstruction')
            endif
            call consumer%finish_iteration(params, cline)
            call assert_real(0.25, params%update_frac, 0., 'completed iteration restores the requested fraction')
            call assert_real(0.25, cline%get_rarg('update_frac'), 0., 'next command uses the requested fraction')
            call assert_true(params%l_update_frac, 'completed iteration restores fractional matching')
            call assert_true(params%l_trail_rec, 'completed iteration restores trailing reconstruction')
            call assert_false(cline%defined('trail_seed'), 'completed iteration leaves no reconstruction handshake')
            call assert_int(12, params%maxits, 'startup transition preserves the iteration budget')
            params%which_iter = 4
            full_update = consumer%begin_iteration(params, cline)
            call assert_false(full_update, 'the next iteration uses the requested sample')
            params%which_iter = 3
        enddo
        ! Full-update workflows need no fractional seed override.
        call consumer%new(STARTUP_SEED_CHAIN)
        params%l_update_frac = .false.
        params%update_frac = 1.
        full_update = consumer%begin_iteration(params, cline)
        call assert_false(full_update, 'a full-update workflow needs no temporary sampling override')
        call consumer%kill
        call producer%kill
        call cline%kill
        call test_pose_checkpoint()
    end subroutine run_all_refine3D_startup_tests

    subroutine test_pose_checkpoint()
        use simple_cmdline,                                only: cmdline
        use simple_external_reference_pose_initialization, only: prepare_pose_checkpoint
        use simple_test_utils,                             only: assert_false, assert_int, assert_true
        use simple_refine3D_stage_plan,                    only: refine3D_initial_grid
        use simple_type_defs,                              only: lp_crop_inf
        class(cmdline), allocatable :: cline
        type(lp_crop_inf) :: grid
        allocate(cline)
        grid = refine3D_initial_grid(128, 1.5, 12., 4.)
        call assert_int(88, grid%box_crop, 'initialization uses the first band even when the last needs a larger box')
        call assert_true(abs(grid%smpd_crop*88. - 192.) < 1.e-4, 'initialization preserves the field of view')
        grid = refine3D_initial_grid(64, 2., 12., 8.)
        call assert_int(64, grid%box_crop, 'a small native box stays native throughout initialization')
        call cline%set('box_crop', 88)
        call cline%set('smpd_crop', 3.)
        call cline%set('nparts', 0)
        call cline%set('mlx', 'auto')
        call prepare_pose_checkpoint(cline, 256, checkpoint_box=128)
        call assert_int(128, cline%get_iarg('box_crop'), 'the checkpoint uses the first refinement stage crop')
        call assert_false(cline%defined('smpd_crop'), 'the CC sampling cannot follow a changed box')
        call assert_int(0, cline%get_iarg('nparts'), 'the checkpoint plans independently')
        call assert_true(cline%get_carg('mlx') == 'auto', 'the checkpoint keeps the requested route')
        call prepare_pose_checkpoint(cline, 256, checkpoint_box=256)
        call assert_int(128, cline%get_iarg('box_crop'), 'a native stage can start from the cropped CC checkpoint')
        call cline%delete('box_crop')
        call prepare_pose_checkpoint(cline, 256, checkpoint_box=256)
        call assert_false(cline%defined('box_crop'), 'a native CC pass and native stage keep native reconstruction')
        call prepare_pose_checkpoint(cline, 256, checkpoint_box=128)
        call assert_int(128, cline%get_iarg('box_crop'), 'a native CC pass can hand off a cropped checkpoint')
        call cline%kill
    end subroutine test_pose_checkpoint

end submodule simple_refine3D_startup_tester
