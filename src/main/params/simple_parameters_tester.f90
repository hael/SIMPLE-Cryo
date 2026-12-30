!@descr: parameter-constructor bindings and execution-directory project ownership
module simple_parameters_tester
use simple_string,         only: string
use simple_test_utils,     only: assert_char, assert_int, assert_real, assert_true, enter_fixture, leave_fixture, &
    tests_failed
use simple_forked_process, only: forked_process, FORK_STATUS_FAILED, FORK_STATUS_STOPPED
use simple_cmdline,        only: cmdline
implicit none
private
public :: run_all_parameters_tests
real, parameter :: SMPD = 1.5

! a process that builds parameters from its command line (a yes/no key's value decides whether it stops)
type, extends(forked_process) :: parameters_child
  contains
    procedure :: execute => build_parameters
end type parameters_child

contains

    subroutine run_all_parameters_tests()
        use simple_defs, only: CWD_GLOB, CWD_GLOB_ORIG
        character(len=:), allocatable :: cwd_before, origin_before
        type(string) :: saved, root
        integer      :: nfail0
        write(*,'(A)') '**** running all parameters tests ****'
        nfail0 = tests_failed
        if( allocated(CWD_GLOB) ) cwd_before = CWD_GLOB
        if( allocated(CWD_GLOB_ORIG) ) origin_before = CWD_GLOB_ORIG
        call enter_fixture('parameters', saved, root)
        call test_cont_prior_binding()
        call test_cont_prior_rejections()
        call test_suite_binding()
        call test_accepted_keys()
        call test_ui_keys_bound()
        call test_yes_no_refused()
        call test_odd_box_refused()
        call test_workflow_crop()
        call test_worker_project_recorded()
        call test_execution_project_copy()
        call test_write_protected_project()
        call test_execution_roles()
        call test_mirr_proj_binding()
        call test_sigma2_anneal_defaults()
        call test_cont_view()
        call test_shift_only()
        call test_envfsc_validation()
        call test_mskfile_relative_path()
        call test_mskfile_rules()
        call test_mskfile_validation()
        call leave_fixture(saved, root, nfail0)
        ! The constructor must not leave directory globals pointing into the removed fixture.
        if( allocated(CWD_GLOB) ) deallocate(CWD_GLOB)
        if( allocated(CWD_GLOB_ORIG) ) deallocate(CWD_GLOB_ORIG)
        if( allocated(cwd_before) ) CWD_GLOB = cwd_before
        if( allocated(origin_before) ) CWD_GLOB_ORIG = origin_before
    end subroutine run_all_parameters_tests

    ! The explicit prior survives the same constructor used by serialized worker commands.
    subroutine test_cont_prior_binding()
        use simple_parameters, only: parameters
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        allocate(params, cline)
        call base_cline(cline)
        call params%new(cline, silent=.true.)
        call assert_char('none', trim(params%cont_prior), 'Cartesian prior defaults off')
        call cline%set('objfun', 'euclid')
        call cline%set('refine', 'cont')
        call cline%set('cont_prior', 'shift')
        call params%new(cline, silent=.true.)
        call assert_char('shift', trim(params%cont_prior), 'Cartesian prior survives parameter construction')
        call cline%set('cont_prior', 'pose')
        call cline%set('cont_prior_rot_sigma', 5.)
        call cline%set('cont_prior_shift_sigma', 2.)
        call params%new(cline, silent=.true.)
        call assert_char('pose', trim(params%cont_prior), 'pose prior survives parameter construction')
        call assert_real(5., params%cont_prior_rot_sigma, 0., 'rotation prior width survives construction')
        call assert_real(2., params%cont_prior_shift_sigma, 0., 'fixed shift prior width stays in Angstroms through construction')
        call cline%kill()
    end subroutine test_cont_prior_binding

    ! Invalid controls fail before matching.
    subroutine test_cont_prior_rejections()
        class(cmdline), allocatable :: cline
        type(parameters_child) :: child
        allocate(cline)
        call base_cline(cline)
        call cline%set('objfun', 'euclid')
        call cline%set('refine', 'cont')
        call cline%set('cont_prior', 'pose')
        call child%start(name=string('PRIOR_RESERVED'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'pose prior without a width is rejected')
        call child%destroy
        call cline%set('cont_prior', 'shift')
        call cline%set('objfun', 'cc')
        call child%start(name=string('PRIOR_OBJECTIVE'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'shift prior rejects correlation scaling')
        call child%destroy
        call cline%kill()
    end subroutine test_cont_prior_rejections

    ! Continuous view solvers on the particle neighborhood routes,
    ! objfun=euclid and nspace_sub = nspace; any other value, band of directions, refinement, state count or objective
    ! stops; another program (the master's children inherit its command line) ignores it
    subroutine test_cont_view()
        use simple_parameters, only: parameters
        class(cmdline),    allocatable :: cline
        class(parameters), allocatable :: params
        type(parameters_child) :: child
        write(*,'(A)') 'test_cont_view'
        allocate(cline, params)
        call base_cline(cline)
        call cline%set('cont_view', 'lm')
        call params%new(cline, silent=.true.)
        call assert_true(.not. params%l_cont_view, 'cont_view is ignored by a program other than the refine3D search')
        call cline%set('prg',        'refine3D')
        call cline%set('refine',     'prob_neigh')
        call cline%set('objfun',     'euclid')
        call cline%set('nspace',     1000)
        call cline%set('nspace_sub', 1000)
        call view_case('PARAMETERS_CONT_VIEW', FORK_STATUS_STOPPED, 'cont_view=lm on refine3D refine=prob_neigh is accepted')
        call cline%set('prob_neigh_mode', 'geom')
        call cline%set('topk', 1)
        call view_case('PARAMETERS_CONT_VIEW_GEOM', FORK_STATUS_STOPPED, 'geom view seeding accepts the existing topk=1')
        call params%new(cline, silent=.true.)
        call assert_int(1, params%topk, 'geometry seed budget is the parsed topk')
        call assert_char('geom', trim(params%prob_neigh_mode), 'geometry view seed mode survives parsing')
        call cline%set('topk', 0)
        call view_case('PARAMETERS_CONT_VIEW_TOPK', FORK_STATUS_FAILED, 'geometry view seeding refuses topk=0')
        call cline%set('topk', 3)
        call cline%set('prob_neigh_mode', 'shc')
        call view_case('PARAMETERS_CONT_VIEW_SHC', FORK_STATUS_FAILED, 'cont_view refuses stochastic seed modes')
        call cline%set('prob_neigh_mode', 'state')
        call cline%set('cont_view', 'lbfgsb')
        call view_case('PARAMETERS_CONT_VIEW_LBFGSB', FORK_STATUS_FAILED, 'cont_view=lbfgsb is rejected')
        call cline%set('cont_view', 'yes')
        call view_case('PARAMETERS_CONT_VIEW_VALUE', FORK_STATUS_FAILED, 'cont_view refuses a value other than no|lm')
        call cline%set('cont_view', 'lm')
        call cline%set('nspace_sub', 500)
        call view_case('PARAMETERS_CONT_VIEW_SUB', FORK_STATUS_FAILED, 'cont_view refuses nspace_sub different from nspace')
        call cline%set('nspace_sub', 1000)
        call cline%set('refine', 'cont')
        call view_case('PARAMETERS_CONT_VIEW_CONT', FORK_STATUS_FAILED, 'cont_view refuses refine=cont')
        call cline%set('refine', 'prob_neigh')
        call cline%set('nstates', 2)
        call view_case('PARAMETERS_CONT_VIEW_STATES', FORK_STATUS_STOPPED, 'image seeds support two states')
        call cline%set('prob_neigh_mode', 'geom')
        call cline%delete('nspace_sub')
        call cline%set('trs', 0.)
        call view_case('PARAMETERS_CONT_VIEW_LOCAL', FORK_STATUS_STOPPED, 'geometric seeds support two states with fixed shifts')
        call cline%set('athres_cont', 0.)
        call view_case('PARAMETERS_CONT_VIEW_ZERO_CONE', FORK_STATUS_STOPPED, 'geom accepts an exact-direction seed cone')
        call cline%delete('nstates')
        call cline%set('objfun', 'cc')
        call view_case('PARAMETERS_CONT_VIEW_CC', FORK_STATUS_FAILED, 'cont_view refuses objfun=cc')
        call cline%kill
    contains
        subroutine view_case( name, expected, label )
            character(len=*), intent(in) :: name, label
            integer,          intent(in) :: expected
            call child%start(name=string(name), cline=cline)
            call child%await_final_status()
            call assert_int(expected, child%status(), label)
            call child%destroy
        end subroutine view_case
    end subroutine test_cont_view

    subroutine test_shift_only()
        use simple_parameters, only: parameters
        class(cmdline),    allocatable :: cline
        class(parameters), allocatable :: params
        type(parameters_child) :: child
        write(*,'(A)') 'test_shift_only'
        allocate(cline, params)
        call base_cline(cline)
        call cline%set('prg', 'refine3D')
        call cline%set('refine', 'shift')
        call cline%set('objfun', 'euclid')
        call cline%set('trs', 3.)
        call params%new(cline, silent=.true.)
        call assert_true(params%l_doshift, 'translation-only refinement searches shifts')
        call cline%set('trs', 0.)
        call child%start(name=string('SHIFT_ONLY_ZERO_BOUND'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'translation-only refinement refuses a zero shift bound')
        call child%destroy
        call cline%set('trs', 3.)
        call cline%set('pose_cont', 'yes')
        call child%start(name=string('SHIFT_ONLY_FOLLOWUP'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'translation-only refinement refuses an angular follow-up')
        call child%destroy
        call cline%kill
    end subroutine test_shift_only

    ! envfsc=yes needs a mask to correct the FSC in (automsk=density or nu) and, on reconstruct3D, the spherical
    ! pair of a refinement iteration (sphere_fsc); a worker part only accumulates and takes it as its master does
    subroutine test_envfsc_validation()
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        class(cmdline),    allocatable :: cline
        class(parameters), allocatable :: params
        class(sp_project), allocatable :: proj
        type(parameters_child) :: child
        write(*,'(A)') 'test_envfsc_validation'
        allocate(cline, params, proj)
        call base_cline(cline)
        call params%new(cline, silent=.true.)
        call assert_true(.not. params%l_envfsc, 'envfsc defaults to no')
        call cline%set('envfsc', 'yes')
        call envfsc_case('PARAMETERS_ENVFSC_NO_MASK', FORK_STATUS_FAILED, 'envfsc=yes is refused under automsk=no')
        call cline%set('automsk', 'tight')
        call envfsc_case('PARAMETERS_ENVFSC_TIGHT', FORK_STATUS_FAILED, 'envfsc=yes is refused under automsk=tight')
        call cline%set('automsk', 'density')
        call envfsc_case('PARAMETERS_ENVFSC_DENSITY', FORK_STATUS_STOPPED, 'envfsc=yes is accepted under automsk=density')
        call params%new(cline, silent=.true.)
        call assert_true(params%l_envfsc, 'envfsc=yes sets its flag')
        call cline%set('automsk',   'nu')
        call cline%set('filt_mode', 'nonuniform')
        call envfsc_case('PARAMETERS_ENVFSC_NU', FORK_STATUS_STOPPED, 'envfsc=yes is accepted under automsk=nu')
        call cline%set('envfsc', 'yess')
        call envfsc_case('PARAMETERS_ENVFSC_YESS', FORK_STATUS_FAILED, 'envfsc refuses a value other than yes or no')
        ! reconstruct3D: only the spherical pair a refinement asks for can be corrected
        call proj%update_projinfo(string('envfsc.simple'))
        call proj%write(string('envfsc.simple'))
        call proj%kill
        call cline%delete('filt_mode')
        call cline%set('prg',      'reconstruct3D')
        call cline%set('projfile', 'envfsc.simple')
        call cline%set('automsk',  'density')
        call cline%set('envfsc',   'yes')
        call envfsc_case('PARAMETERS_ENVFSC_STANDALONE', FORK_STATUS_FAILED, &
            &'a standalone reconstruct3D refuses envfsc=yes')
        call cline%set('sphere_fsc', 'yes')
        call envfsc_case('PARAMETERS_ENVFSC_SPHERE_PAIR', FORK_STATUS_STOPPED, &
            &'a refinement''s reconstruction child takes envfsc=yes with its spherical pair')
        call cline%delete('sphere_fsc')
        call cline%set('part',   1)
        call cline%set('nparts', 2)
        call envfsc_case('PARAMETERS_ENVFSC_WORKER', FORK_STATUS_STOPPED, 'a reconstruct3D worker part takes envfsc=yes')
        call cline%delete('part')
        call cline%delete('nparts')
        call cline%set('automsk', 'no')
        call cline%set('envfsc',  'no')
        call cline%set('sphere_fsc', 'startup')
        call envfsc_case('PARAMETERS_ENVFSC_STARTUP', FORK_STATUS_STOPPED, &
            &'the spherical startup child (automsk=no, envfsc=no) validates')
        call cline%kill
    contains
        subroutine envfsc_case( name, expected, label )
            character(len=*), intent(in) :: name, label
            integer,          intent(in) :: expected
            call child%start(name=string(name), cline=cline)
            call child%await_final_status()
            call assert_int(expected, child%status(), label)
            call child%destroy
        end subroutine envfsc_case
    end subroutine test_envfsc_validation

    ! the command line every test here starts from
    subroutine base_cline( cline )
        class(cmdline), intent(inout) :: cline
        call cline%set('prg', 'cont_refine3D_1jxy')
        call cline%set('mkdir', 'no')
        call cline%set('box', 32)
        call cline%set('smpd', SMPD)
        call cline%set('mskdiam', 12.)
        call cline%set('nthr', 1)
    end subroutine base_cline

    subroutine test_mirr_proj_binding()
        use simple_parameters, only: parameters
        use simple_cmdline,    only: cmdline
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        allocate(params, cline)
        call cline%set('box',32)
        call cline%set('smpd',SMPD)
        call cline%set('mskdiam',12.)
        call cline%set('nthr',1)
        call params%new(cline,silent=.true.)
        call assert_char('no',params%mirr_proj,'projection mirroring defaults to no')
        call assert_char('no',params%sigma2_anneal,'sigma annealing defaults to no')
        call assert_char('no',params%nsample_auto,'the automatic sample defaults to no')
        call cline%set('mirr_proj','yes')
        call cline%set('sigma2_anneal','yes')
        call cline%set('nsample_auto','yes')
        call cline%set('sigma2_weight_start',0.5)
        call cline%set('sigma2_weight_end',1.)
        call cline%set('sigma2_weight',0.75)
        call params%new(cline,silent=.true.)
        call assert_char('yes',params%mirr_proj,'projection mirroring survives parameter construction')
        call assert_char('yes',params%sigma2_anneal,'sigma annealing survives parameter construction')
        call assert_char('yes',params%nsample_auto,'the automatic sample survives parameter construction')
        call assert_real(0.5,params%sigma2_weight_start,1.e-6,'sigma ramp start survives construction')
        call assert_real(1.,params%sigma2_weight_end,1.e-6,'sigma ramp end survives construction')
        call assert_real(0.75,params%sigma2_weight,1.e-6,'worker sigma weight survives construction')
        call cline%set('sigma2_weight_start',-1.)
        call cline%set('sigma2_weight',-0.5)
        call params%new(cline,silent=.true.)
        call assert_char('yes',params%sigma2_anneal,'enabled sigma annealing accepts the white start')
        call assert_real(-1.,params%sigma2_weight_start,1.e-6,'sigma ramp starts at the white ceiling')
        call assert_real(-0.5,params%sigma2_weight,1.e-6,'negative worker sigma weight survives construction')
        call cline%kill()
    end subroutine test_mirr_proj_binding

    subroutine test_sigma2_anneal_defaults()
        use simple_default_clines, only: set_refine2D_defaults
        class(cmdline), allocatable :: cline
        write(*,'(A)') 'test_sigma2_anneal_defaults'
        allocate(cline)
        call cline%set('mskdiam',12.)
        call set_refine2D_defaults(cline)
        call assert_true(.not. cline%defined('sigma2_weight_start'),'default refine2D adds no annealing ramp')
        call cline%set('sigma2_anneal','no')
        call set_refine2D_defaults(cline)
        call assert_true(.not. cline%defined('sigma2_weight_start'),'disabled annealing adds no ramp')
        call cline%set('sigma2_anneal','yes')
        call set_refine2D_defaults(cline)
        call assert_real(-1.,cline%get_rarg('sigma2_weight_start'),0.,'standalone annealing starts white')
        call cline%set('sigma2_weight_start',0.5)
        call set_refine2D_defaults(cline)
        call assert_real(0.5,cline%get_rarg('sigma2_weight_start'),0.,'explicit stage start overrides the white default')
        call cline%kill()
    end subroutine test_sigma2_anneal_defaults

    ! The parameter constructor must retain the selector before the expensive simulation.
    subroutine test_suite_binding()
        use simple_parameters, only: parameters
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        write(*,'(A)') 'test_suite_binding'
        allocate(params, cline)
        call base_cline(cline)
        call params%new(cline, silent=.true.)
        call assert_char('', trim(params%suite), 'suite parser: default selects the full gate')
        call cline%set('suite', 'nu_handoff')
        call params%new(cline, silent=.true.)
        call assert_char('nu_handoff', trim(params%suite), 'suite parser: focused NU handoff survives construction')
        call cline%set('suite', 'all')
        call params%new(cline, silent=.true.)
        call assert_char('all', trim(params%suite), 'suite parser: explicit full gate survives construction')
        call cline%kill()
    end subroutine test_suite_binding

    ! the accepted keys are the components of type(parameters) the generator reads, up to its end:
    ! no dummy argument of an interface after it, no fragment of an array constructor, no derived field
    subroutine test_accepted_keys()
        use simple_args, only: args
        type(args) :: accepted
        write(*,'(A)') 'test_accepted_keys'
        accepted = args()
        call assert_true(accepted%is_present('mul'),         'mul is an accepted key')
        call assert_true(accepted%is_present('import_type'), 'import_type is an accepted key')
        call assert_true(accepted%is_present('gold_std_stage'), 'gold_std_stage is an accepted key')
        call assert_true(.not. accepted%is_present('cntfile'),       'cntfile (a dummy argument after the type) is no key')
        call assert_true(.not. accepted%is_present('silent'),        'silent (a dummy argument after the type) is no key')
        call assert_true(.not. accepted%is_present('final_planned'), 'final_planned (a function result) is no key')
        call assert_true(.not. accepted%is_present('1.0]'),          'an array constructor''s fragment is no key')
        call assert_true(.not. accepted%is_present('l_update_frac'), 'a derived flag is no key')
    end subroutine test_accepted_keys

    ! UI inputs that were accepted but never bound (the field kept its default)
    subroutine test_ui_keys_bound()
        use simple_parameters, only: parameters
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        write(*,'(A)') 'test_ui_keys_bound'
        allocate(params, cline)
        call base_cline(cline)
        call cline%set('mul', 2.5)
        call cline%set('import_type', 'mic')
        call cline%set('tiltgroupmax', 3.)
        call assert_int(0, params%gold_std_stage, 'gold-standard start stage defaults to workflow policy')
        call cline%set('gold_std_stage', 4)
        call params%new(cline, silent=.true.)
        call assert_real(2.5, params%mul, 1.e-6, 'mul binds (oriops, volops)')
        call assert_char('mic', trim(params%import_type), 'import_type binds (import_starproject)')
        call assert_real(3., params%tiltgroupmax, 1.e-6, 'tiltgroupmax binds')
        call assert_int(4, params%gold_std_stage, 'gold_std_stage binds')
        call cline%kill()
    end subroutine test_ui_keys_bound

    ! a yes/no key refuses any other value; a len=3 field would otherwise keep 'yes' of 'yess'
    subroutine test_yes_no_refused()
        class(cmdline), allocatable :: cline
        type(parameters_child) :: child
        write(*,'(A)') 'test_yes_no_refused'
        allocate(cline)
        call base_cline(cline)
        call cline%set('async', 'yes')
        call child%start(name=string('PARAMETERS_YES'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_STOPPED, child%status(), 'a yes/no key takes yes')
        call child%destroy
        call cline%set('async', 'yess')
        call child%start(name=string('PARAMETERS_YESS'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'a yes/no key refuses yess')
        call child%destroy
        call cline%set('async', 'true')
        call child%start(name=string('PARAMETERS_TRUE'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'a yes/no key refuses true')
        call child%destroy
        call cline%delete('async')
        call cline%set('sigma2_anneal', 'yess')
        call child%start(name=string('PARAMETERS_SIGMA2_ANNEAL_INVALID'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'sigma2_anneal refuses misspelled yes')
        call child%destroy
        call cline%set('sigma2_anneal', 'flat')
        call child%start(name=string('PARAMETERS_SIGMA2_FLAT'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'sigma2_anneal refuses the retired flat value')
        call child%destroy
        call cline%set('sigma2_anneal', 'no')
        call cline%set('nsample_auto', 'auto')
        call child%start(name=string('PARAMETERS_NSAMPLE_AUTO_INVALID'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'nsample_auto refuses a value other than yes or no')
        call child%destroy
        call cline%delete('nsample_auto')
        call cline%set('sigma2_weight_start', -1.)
        call child%start(name=string('PARAMETERS_SIGMA2_NEGATIVE_NO'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'a weight below 0 needs sigma2_anneal=yes')
        call child%destroy
        call cline%kill()
    end subroutine test_yes_no_refused

    ! working grids are even: an odd box or box_crop stops at new
    subroutine test_odd_box_refused()
        class(cmdline), allocatable :: cline
        type(parameters_child) :: child
        write(*,'(A)') 'test_odd_box_refused'
        allocate(cline)
        call base_cline(cline)
        call cline%set('box', 33)
        call child%start(name=string('PARAMETERS_ODD_BOX'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'an odd box stops')
        call child%destroy
        call cline%set('box', 32)
        call cline%set('box_crop', 31)
        call child%start(name=string('PARAMETERS_ODD_BOX_CROP'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'an odd box_crop stops')
        call child%destroy
        call cline%set('box_crop', 30)
        call child%start(name=string('PARAMETERS_EVEN_BOX_CROP'), cline=cline)
        call child%await_final_status()
        call assert_int(FORK_STATUS_STOPPED, child%status(), 'an even box_crop passes')
        call child%destroy
        call cline%kill()
    end subroutine test_odd_box_refused

    subroutine test_workflow_crop()
        use simple_fileio,     only: del_file
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        class(sp_project), allocatable :: proj
        allocate(params, cline, proj)
        call proj%update_projinfo(string('workflow_crop.simple'))
        call proj%write(string('workflow_crop.simple'))
        call proj%kill
        call base_cline(cline)
        call cline%set('prg', 'refine3D_auto')
        call cline%set('projfile', 'workflow_crop.simple')
        call cline%set('pgrp', 'c1')
        call cline%set('box', 64)
        call cline%set('box_crop', 0)
        call params%new(cline, silent=.true.)
        call assert_true(.not. cline%defined('box_crop'), 'zero leaves the workflow free to autoscale')
        call assert_real(SMPD, params%smpd_crop, 0., 'sampling starts at the native grid')
        call cline%set('box_crop', 32)
        call params%new(cline, silent=.true.)
        call assert_int(32, params%box_crop, 'the explicit workflow crop survives')
        call assert_real(2. * SMPD, params%smpd_crop, 0., 'the crop preserves the physical box')
        call cline%kill()
        call del_file(string('workflow_crop.simple'))
    end subroutine test_workflow_crop

    ! a partition worker's project is recorded at new (the project writers refuse it); a stream job's is not
    subroutine test_worker_project_recorded()
        use simple_parameters, only: parameters
        use simple_defs,       only: l_distr_worker_glob, worker_projfile_glob
        use simple_syslib,     only: simple_abspath
        use simple_sp_project, only: sp_project
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        class(sp_project), allocatable :: proj
        type(string) :: absname
        write(*,'(A)') 'test_worker_project_recorded'
        allocate(params, cline, proj)
        call proj%update_projinfo(string('worker_recorded.simple'))
        call proj%write(string('worker_recorded.simple'))
        call proj%kill
        absname = simple_abspath(string('worker_recorded.simple'))
        call base_cline(cline)
        call cline%set('projfile', 'worker_recorded.simple')
        call cline%set('part',     1)
        call cline%set('nparts',   2)
        call params%new(cline, silent=.true.)
        call assert_true(allocated(worker_projfile_glob), 'a partition worker records its project')
        if( allocated(worker_projfile_glob) ) call assert_char(absname%to_char(), worker_projfile_glob, &
            &'the recorded project is the worker''s input')
        call cline%set('stream', 'yes')
        call params%new(cline, silent=.true.)
        call assert_true(.not. allocated(worker_projfile_glob), 'a stream job owns its job project')
        call cline%delete('part')
        call cline%delete('stream')
        call params%new(cline, silent=.true.)
        call assert_true(.not. l_distr_worker_glob, 'the next new is no worker')
        call cline%kill()
    end subroutine test_worker_project_recorded

    ! A public workflow owns a copy of its project in its numbered run directory. The role its front door sets
    ! decides this, not the executable's path: a build path containing 'private' made a public run a worker.
    subroutine test_execution_project_copy()
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        use simple_fileio,     only: filepath
        use simple_syslib,     only: file_exists, simple_getcwd
        use simple_ui,         only: make_ui
        use simple_exec_role,  only: exec_role, EXEC_ROLE_PUBLIC
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        class(sp_project), allocatable :: proj
        type(string) :: saved, root, input_project, run_project, cwd, cline_project
        integer      :: nfail0
        write(*,'(A)') 'test_execution_project_copy'
        allocate(params, cline, proj)
        call make_ui
        nfail0 = tests_failed
        call enter_fixture('execution_context', saved, root)
        input_project = filepath(root, 'input.simple')
        run_project   = filepath(filepath(root, '1_context'), 'input.simple')
        call proj%update_projinfo(input_project)
        call proj%os_ptcl2D%new(1, is_ptcl=.true.)
        call proj%os_ptcl2D%set(1, 'state', 1)
        call proj%write(input_project)
        call proj%kill
        call base_cline(cline)
        call cline%set('prg',      'make_cavgs')
        call cline%set('projfile', input_project)
        call cline%set('oritype',  'ptcl2D')
        call cline%set('mkdir',    'yes')
        call cline%set('dir_exec', 'context')
        call params%new(cline, silent=.true.)
        call assert_true(exec_role() == EXEC_ROLE_PUBLIC, 'a process runs the public role unless its front door sets another')
        call assert_true(params%sp_required, 'a public project workflow requires its project')
        call assert_true(file_exists(run_project), 'mkdir copies the input project to the run directory')
        call simple_getcwd(cwd)
        call assert_char(root%to_char()//'/1_context', cwd%to_char(), 'a public run enters its numbered directory')
        call assert_char(run_project%to_char(), params%projfile%to_char(), 'parameters point to the run project')
        cline_project = cline%get_carg('projfile')
        call assert_char(run_project%to_char(), cline_project%to_char(), 'child commands inherit the run project')
        call proj%read_segment('ptcl2D', params%projfile)
        call proj%os_ptcl2D%set(1, 'state', 0)
        call proj%write_segment_inside('ptcl2D', params%projfile)
        call proj%kill
        call proj%read_segment('ptcl2D', input_project)
        call assert_int(1, proj%os_ptcl2D%get_state(1), 'writing the run project leaves the input state unchanged')
        call proj%kill
        if( file_exists(run_project) )then
            call proj%read_segment('ptcl2D', run_project)
            call assert_int(0, proj%os_ptcl2D%get_state(1), 'the changed state belongs to the run project')
            call proj%kill
        endif
        call cline%kill
        call leave_fixture(saved, root, nfail0)
    end subroutine test_execution_project_copy

    ! The parameters read a project they do not write: one on read-only storage binds like any other
    subroutine test_write_protected_project()
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        use simple_fileio,     only: filepath
        use simple_syslib,     only: simple_chmod
        use simple_ui,         only: make_ui
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        class(sp_project), allocatable :: proj
        type(string) :: saved, root, input_project
        integer      :: nfail0, stat
        write(*,'(A)') 'test_write_protected_project'
        allocate(params, cline, proj)
        call make_ui
        nfail0 = tests_failed
        call enter_fixture('write_protected', saved, root)
        input_project = filepath(root, 'input.simple')
        call proj%update_projinfo(input_project)
        call proj%os_ptcl2D%new(3, is_ptcl=.true.)
        call proj%write(input_project)
        call proj%kill
        stat = simple_chmod(input_project, 'a-w')
        call assert_int(0, stat, 'the project file is write-protected')
        call base_cline(cline)
        call cline%set('prg',      'make_cavgs')
        call cline%set('projfile', input_project)
        call cline%set('oritype',  'ptcl2D')
        call cline%set('mkdir',    'no')
        call params%new(cline, silent=.true.)
        call assert_int(3, params%nptcls, 'the particle count comes from the write-protected project')
        stat = simple_chmod(input_project, 'u+w')
        call cline%kill
        call leave_fixture(saved, root, nfail0)
    end subroutine test_write_protected_project

    ! The other roles of the same public program: an internal one (a part, a lane, an internal job) makes no run
    ! directory, needs no project and leaves the project where it is; a stream one takes dir_exec as its run
    ! directory, unnumbered
    subroutine test_execution_roles()
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        use simple_fileio,     only: filepath
        use simple_syslib,     only: file_exists, dir_exists, simple_getcwd
        use simple_ui,         only: make_ui
        use simple_exec_role,  only: set_exec_role, EXEC_ROLE_PUBLIC, EXEC_ROLE_STREAM, EXEC_ROLE_INTERNAL
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        class(sp_project), allocatable :: proj
        type(string) :: saved, root, input_project, cwd
        integer      :: nfail0
        write(*,'(A)') 'test_execution_roles'
        call make_ui
        nfail0 = tests_failed
        call enter_fixture('execution_roles', saved, root)
        input_project = filepath(root, 'input.simple')
        allocate(proj)
        call proj%update_projinfo(input_project)
        call proj%os_ptcl2D%new(1, is_ptcl=.true.)
        call proj%os_ptcl2D%set(1, 'state', 1)
        call proj%write(input_project)
        call proj%kill
        ! internal
        call set_exec_role(EXEC_ROLE_INTERNAL)
        allocate(params, cline)
        call base_cline(cline)
        call cline%set('prg',      'make_cavgs')
        call cline%set('projfile', input_project)
        call cline%set('oritype',  'ptcl2D')
        call cline%set('mkdir',    'yes')
        call cline%set('dir_exec', 'context')
        call params%new(cline, silent=.true.)
        call simple_getcwd(cwd)
        call assert_char(root%to_char(), cwd%to_char(), 'an internal run stays in its launch directory')
        call assert_true(.not. dir_exists(filepath(root, '1_context')), 'an internal run makes no run directory')
        call assert_true(.not. params%sp_required, 'an internal run needs no project of its own')
        call assert_char(input_project%to_char(), params%projfile%to_char(), 'an internal run keeps the project it is given')
        call cline%kill
        deallocate(params, cline)
        ! stream
        call set_exec_role(EXEC_ROLE_STREAM)
        allocate(params, cline)
        call base_cline(cline)
        call cline%set('prg',      'make_cavgs')
        call cline%set('projfile', input_project)
        call cline%set('oritype',  'ptcl2D')
        call cline%set('mkdir',    'yes')
        call cline%set('dir_exec', 'context')
        call params%new(cline, silent=.true.)
        call simple_getcwd(cwd)
        call assert_char(root%to_char()//'/context', cwd%to_char(), 'a stream run enters dir_exec as given')
        call assert_true(file_exists(filepath(filepath(root, 'context'), 'input.simple')), &
            &'a stream run copies its project into dir_exec')
        call cline%kill
        call set_exec_role(EXEC_ROLE_PUBLIC)
        call leave_fixture(saved, root, nfail0)
    end subroutine test_execution_roles

    ! A relative mskfile given with mkdir=yes is the caller's file: the run enters its numbered directory and both
    ! the parameters and the command line its children inherit hold the absolute path of the launch directory's file
    subroutine test_mskfile_relative_path()
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        use simple_image,      only: image
        use simple_fileio,     only: filepath
        use simple_syslib,     only: simple_getcwd
        use simple_ui,         only: make_ui
        class(parameters), allocatable :: params
        class(cmdline),    allocatable :: cline
        class(sp_project), allocatable :: proj
        type(image)  :: msk
        type(string) :: saved, root, input_project, mask_abs, cwd, given
        integer      :: nfail0
        write(*,'(A)') 'test_mskfile_relative_path'
        allocate(params, cline, proj)
        call make_ui
        nfail0 = tests_failed
        call enter_fixture('mskfile_path', saved, root)
        input_project = filepath(root, 'input.simple')
        call proj%update_projinfo(input_project)
        call proj%os_ptcl2D%new(1, is_ptcl=.true.)
        call proj%os_ptcl2D%set(1, 'state', 1)
        call proj%write(input_project)
        call proj%kill
        call msk%new([8,8,8], SMPD)
        msk = 1.
        call msk%write(string('focus.mrc'))
        call msk%kill
        mask_abs = filepath(root, 'focus.mrc')
        call base_cline(cline)
        call cline%set('prg',       'refine3D')
        call cline%set('projfile',  input_project)
        call cline%set('mkdir',     'yes')
        call cline%set('dir_exec',  'focus')
        call cline%set('filt_mode', 'nonuniform')
        call cline%set('mskfile',   'focus.mrc')
        call params%new(cline, silent=.true.)
        call simple_getcwd(cwd)
        call assert_char(root%to_char()//'/1_focus', cwd%to_char(), 'mskfile: the run entered its numbered directory')
        given = cline%get_carg('mskfile')
        call assert_char(mask_abs%to_char(), given%to_char(), &
            &'a relative mskfile under mkdir=yes is the caller''s file, absolute, on the command line')
        call assert_char(mask_abs%to_char(), params%mskfile%to_char(), &
            &'a relative mskfile under mkdir=yes is the caller''s file, absolute, in the parameters')
        call cline%kill
        call leave_fixture(saved, root, nfail0)
    end subroutine test_mskfile_relative_path

    ! The rules of the focus mask as pure functions, every combination against the truth table written out here:
    ! the automask mode (a mskfile makes it file unless automsk is given), the refusal of a pair that disagrees, the
    ! programs that refuse a mskfile, the centring a mskfile turns off, and the commanders' default
    subroutine test_mskfile_rules()
        use simple_mskfile_rules, only: automsk_with_mskfile, automsk_refusal, mskfile_program_refusal, &
            &standalone_reconstruct3D, center_with_mskfile, set_mskfile_automsk
        character(len=7),  parameter   :: MODES(5) = [character(len=7) :: 'no', 'density', 'nu', 'file', 'tight']
        character(len=18), parameter   :: PRGS(10) = [character(len=18) :: 'reconstruct3D', 'reconstruct3D_wave', &
            &'solve3D', 'solve3D_cavgs', 'solve3D_addon', 'refine3D', 'refine3D_auto', 'refine3D_states', &
            &'classify3D_refs', 'flex_pca']
        class(cmdline),    allocatable :: cline
        type(string) :: got
        integer      :: i, j, k, m, nbad
        logical      :: given, msk, sph, part, refused, expected
        write(*,'(A)') 'test_mskfile_rules'
        ! the mode: file for a mskfile without a given automsk, the given or default mode otherwise
        nbad = 0
        do m = 1, size(MODES)
            do i = 0, 1
                do j = 0, 1
                    given = i == 1
                    msk   = j == 1
                    if( msk .and. .not. given )then
                        if( trim(automsk_with_mskfile(trim(MODES(m)), given, msk)) /= 'file' ) nbad = nbad + 1
                    else
                        if( trim(automsk_with_mskfile(trim(MODES(m)), given, msk)) /= trim(MODES(m)) ) nbad = nbad + 1
                    endif
                enddo
            enddo
        enddo
        call assert_int(0, nbad, 'automsk_with_mskfile: file exactly when a mskfile comes without automsk')
        ! the refusal: a mskfile with any mode but file, or file without a mskfile
        nbad = 0
        do m = 1, size(MODES)
            do j = 0, 1
                msk      = j == 1
                expected = (msk .and. trim(MODES(m)) /= 'file') .or. (.not. msk .and. trim(MODES(m)) == 'file')
                refused  = len(automsk_refusal(trim(MODES(m)), msk)) > 0
                if( refused .neqv. expected ) nbad = nbad + 1
            enddo
        enddo
        call assert_int(0, nbad, 'automsk_refusal: refused exactly when automsk and the mskfile disagree')
        call assert_true(index(automsk_refusal('density', .true.), 'mskfile sets automsk=file') > 0, &
            &'automsk_refusal names the rule')
        ! the programs: reconstruct3D only standalone, reconstruct3D_wave and solve3D's always, the refinements never
        nbad = 0
        do i = 1, size(PRGS)
            do j = 0, 1
                do k = 0, 1
                    sph  = j == 1
                    part = k == 1
                    select case(trim(PRGS(i)))
                        case('reconstruct3D')
                            expected = .not. sph .and. .not. part
                        case('reconstruct3D_wave','solve3D','solve3D_cavgs','solve3D_addon')
                            expected = .true.
                        case DEFAULT
                            expected = .false.
                    end select
                    refused = len(mskfile_program_refusal(trim(PRGS(i)), sph, part)) > 0
                    if( refused .neqv. expected ) nbad = nbad + 1
                    if( standalone_reconstruct3D(trim(PRGS(i)), sph, part) .neqv. &
                        &(trim(PRGS(i)) == 'reconstruct3D' .and. .not. sph .and. .not. part) ) nbad = nbad + 1
                enddo
            enddo
        enddo
        call assert_int(0, nbad, 'mskfile_program_refusal: a standalone reconstruct3D, the wave and solve3D programs')
        call assert_true(index(mskfile_program_refusal('reconstruct3D', .false., .false.), 'no point in giving mskfile') > 0, &
            &'a standalone reconstruct3D says there is no point in a mskfile')
        ! the centring: off with a mskfile, as given without one
        call assert_char('no',  trim(center_with_mskfile('yes', .true.)),  'center=yes is turned off by a mskfile')
        call assert_char('no',  trim(center_with_mskfile('no',  .true.)),  'center=no stays off with a mskfile')
        call assert_char('yes', trim(center_with_mskfile('yes', .false.)), 'center=yes stays without a mskfile')
        call assert_char('no',  trim(center_with_mskfile('no',  .false.)), 'center=no stays without a mskfile')
        ! the commanders' default
        allocate(cline)
        call set_mskfile_automsk(cline)
        call assert_true(.not. cline%defined('automsk'), 'a line without a mskfile is left to the commander''s default')
        call cline%kill
        call cline%set('mskfile', 'focus.mrc')
        call set_mskfile_automsk(cline)
        got = cline%get_carg('automsk')
        call assert_char('file', got%to_char(), 'a mskfile makes the default file')
        call cline%set('automsk', 'density')
        call set_mskfile_automsk(cline)
        got = cline%get_carg('automsk')
        call assert_char('density', got%to_char(), 'a given automsk stays, the parameters judge it')
        call cline%kill
    end subroutine test_mskfile_rules

    ! The rules as the parameters apply them: refine3D with a mskfile runs file without centring; each refusal (another
    ! mode, no NU filter, a standalone reconstruct3D, the wave, standalone masking) against its control; flex_pca keeps
    ! its own mode
    subroutine test_mskfile_validation()
        use simple_parameters, only: parameters
        use simple_sp_project, only: sp_project
        use simple_image,      only: image
        class(cmdline),    allocatable :: cline
        class(parameters), allocatable :: params
        class(sp_project), allocatable :: proj
        type(parameters_child) :: child
        type(image)            :: msk
        type(string)           :: got
        write(*,'(A)') 'test_mskfile_validation'
        allocate(cline, params, proj)
        call msk%new([8,8,8], SMPD)
        msk = 1.
        call msk%write(string('focus_rules.mrc'))
        call msk%kill
        call proj%update_projinfo(string('focus_rules.simple'))
        call proj%write(string('focus_rules.simple'))
        call proj%kill
        call base_cline(cline)
        call cline%set('prg',       'refine3D')
        call cline%set('projfile',  'focus_rules.simple')
        call cline%set('filt_mode', 'nonuniform')
        call cline%set('mskfile',   'focus_rules.mrc')
        call params%new(cline, silent=.true.)
        call assert_char('file', trim(params%automsk), 'a mskfile on refine3D sets automsk=file')
        call assert_char('no', trim(params%center), 'a mskfile turns refine3D''s default centring off')
        got = cline%get_carg('center')
        call assert_char('no', got%to_char(), 'the children inherit center=no')
        call validation_case('MSKFILE_ACCEPTED', FORK_STATUS_STOPPED, 'refine3D with a mskfile and the NU filter')
        call cline%set('envfsc', 'yes')
        call validation_case('MSKFILE_ENVFSC', FORK_STATUS_STOPPED, 'envfsc=yes takes automsk=file')
        call cline%delete('envfsc')
        call cline%set('automsk', 'file')
        call validation_case('MSKFILE_FILE_GIVEN', FORK_STATUS_STOPPED, 'automsk=file given with a mskfile')
        call cline%set('automsk', 'density')
        call validation_case('MSKFILE_DENSITY', FORK_STATUS_FAILED, 'a mskfile stops under automsk=density')
        call cline%set('automsk', 'no')
        call validation_case('MSKFILE_NO', FORK_STATUS_FAILED, 'a mskfile stops under automsk=no')
        call cline%set('automsk', 'nu')
        call validation_case('MSKFILE_NU', FORK_STATUS_FAILED, 'a mskfile stops under automsk=nu')
        call cline%delete('automsk')
        call cline%set('filt_mode', 'none')
        call validation_case('MSKFILE_NO_NU_FILTER', FORK_STATUS_FAILED, 'automsk=file stops without the NU filter')
        call cline%set('filt_mode', 'nonuniform_lpset')
        call validation_case('MSKFILE_NU_LPSET', FORK_STATUS_STOPPED, 'automsk=file takes filt_mode=nonuniform_lpset')
        call cline%delete('mskfile')
        call cline%set('automsk', 'file')
        call validation_case('FILE_WITHOUT_MSKFILE', FORK_STATUS_FAILED, 'automsk=file stops without a mskfile')
        call cline%delete('automsk')
        call cline%set('mskfile', 'focus_rules.mrc')
        call cline%set('prg', 'reconstruct3D')
        call validation_case('MSKFILE_STANDALONE_REC', FORK_STATUS_FAILED, 'a standalone reconstruct3D refuses a mskfile')
        call cline%delete('mskfile')
        call validation_case('STANDALONE_REC_CONTROL', FORK_STATUS_STOPPED, 'control: the same reconstruct3D without it')
        call cline%set('mskfile', 'focus_rules.mrc')
        call cline%set('sphere_fsc', 'yes')
        call validation_case('MSKFILE_REC_SPHERE_PAIR', FORK_STATUS_STOPPED, &
            &'a refinement''s reconstruction (sphere_fsc) takes the mskfile')
        call cline%delete('sphere_fsc')
        call cline%set('part',   1)
        call cline%set('nparts', 2)
        call validation_case('MSKFILE_REC_PART', FORK_STATUS_STOPPED, 'a reconstruction part takes the mskfile')
        call cline%delete('part')
        call cline%delete('nparts')
        call cline%set('prg', 'reconstruct3D_wave')
        call validation_case('MSKFILE_WAVE', FORK_STATUS_FAILED, 'reconstruct3D_wave refuses a mskfile')
        call cline%delete('mskfile')
        call validation_case('WAVE_CONTROL', FORK_STATUS_STOPPED, 'control: the same reconstruct3D_wave without it')
        call cline%set('mskfile', 'focus_rules.mrc')
        call cline%set('prg', 'automask')
        call cline%set('automsk', 'file')
        call validation_case('MSKFILE_AUTOMASK', FORK_STATUS_FAILED, 'standalone masking refuses automsk=file')
        call cline%delete('mskfile')
        call cline%set('automsk', 'density')
        call validation_case('AUTOMASK_CONTROL', FORK_STATUS_STOPPED, 'control: standalone masking under automsk=density')
        call cline%set('mskfile', 'focus_rules.mrc')
        call cline%delete('automsk')
        call cline%set('prg', 'flex_pca')
        call cline%delete('filt_mode')
        call params%new(cline, silent=.true.)
        call assert_char('no', trim(params%automsk), 'flex_pca keeps its own automsk beside a mskfile')
        call cline%kill
    contains
        subroutine validation_case( name, expected, label )
            character(len=*), intent(in) :: name, label
            integer,          intent(in) :: expected
            call child%start(name=string(name), cline=cline)
            call child%await_final_status()
            call assert_int(expected, child%status(), label)
            call child%destroy
        end subroutine validation_case
    end subroutine test_mskfile_validation

    subroutine build_parameters( self, cline )
        use simple_parameters, only: parameters
        class(parameters_child), intent(inout) :: self
        class(cmdline),          intent(inout) :: cline
        class(parameters), allocatable :: params
        allocate(params)
        call params%new(cline, silent=.true.)
    end subroutine build_parameters

end module simple_parameters_tester
