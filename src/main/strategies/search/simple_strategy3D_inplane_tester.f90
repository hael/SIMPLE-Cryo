!@descr: tests for the refine3D search's in-plane angle, shift and view refinement
module simple_strategy3D_inplane_tester
use simple_core_module_api,         only: sp, dp, PI, DPI
use simple_rnd,                     only: gasdev, ran3
use simple_cmdline,                 only: cmdline
use simple_parameters,              only: parameters
use simple_string,                  only: string
use simple_ui,                      only: make_ui
use simple_refine3D_strategy,       only: strip_refine3D_search_only_args
use simple_strategy3D_alloc,        only: clean_strategy3D, closest_direction, prep_strategy3D, s3D
use simple_strategy3D_greedy,       only: strategy3D_greedy
use simple_strategy3D_greedy_inpl,  only: strategy3D_greedy_inpl
use simple_strategy3D_shc,          only: strategy3D_shc
use simple_oris,                    only: oris
use simple_ori,                     only: ori
use simple_sym,                     only: sym
use simple_strategy3D_srch,         only: strategy3D_srch, strategy3D_spec, view_solve
use simple_polarft_calc,            only: SHIFTMAP_WINDOW, shift_ptcl2ref, shift_ref2ptcl
use simple_builder,                 only: builder
use simple_image,                   only: image
use simple_syslib,                  only: del_file
use simple_matcher_smpl_and_lplims, only: set_bp_range3D
use simple_shiftmap_srch,           only: setup_shiftmap_srch
use simple_strategy3D_utils,        only: resolve_inplane_e3, candidate_pose, assign_ori
use simple_pftc_shsrch_grad,        only: pftc_shsrch_grad
use simple_matcher_2Dprep,          only: prepimg4align
use simple_matcher_ptcl_io,         only: prep_rec_observation, prep_rec_observation_ptcl, pass_team, killimgbatch, &
    &rec_state_half
use simple_memoize_ft_maps,         only: memoize_ft_maps
use simple_matcher_ptcl_batch,      only: check_pass_team, alloc_ptcl_imgs
use simple_forked_process,          only: forked_process, FORK_STATUS_FAILED
use simple_defs,                    only: nthr_glob
use simple_test_polar_fixture,      only: rotate_half_ring, shift_args
use simple_test_pftc_ref_fixture,   only: pftc_planted, pftc_planted_spec
use simple_test_pftc_match_fixture, only: pftc_match_device_host
use simple_polarft_mlx_tester,      only: LOWS_MAX_NATS
use simple_matcher_gpu_pass,        only: matcher_gpu_pass
use simple_pftc_device,             only: pftc_match_device
use simple_pftc_device_factory,     only: make_pftc_match_device
use simple_compute_route,           only: gpu_route_built
use simple_gpu_array_device,        only: gpu_array
use simple_gpu_budget,              only: gpu_budget
use simple_gpu_device,              only: gpu_session, gpu_device
use simple_gpu_traffic,             only: gpu_traffic
use simple_test_utils
use, intrinsic :: iso_fortran_env, only: int64
!$ use omp_lib,                    only: omp_get_max_threads, omp_set_num_threads
implicit none
private
public :: run_all_strategy3D_inplane_tests, run_all_strategy3D_inplane_lib_tests, run_search_poses_lib_tests
public :: run_search_device_tests

! a pass on a team larger than nthr_glob, which must stop
type, extends(forked_process) :: oversized_team_pass
  contains
    procedure :: execute => run_oversized_team_pass
end type oversized_team_pass

! selects a state half among particles of which one is in no half (eo=-1), which must stop
type, extends(forked_process) :: halfless_selection
  contains
    procedure :: execute => select_halfless
end type halfless_selection

! the continuous view refinement's recovery fixture: the 4-blob phantom of
! simple_pftc_inplane_tester (box 64, 1.3 A), the nearest of 1,000 cells, a particle 3 deg off in view, 17.3 deg in-plane
! and (1.4, -0.6) px; the floor 0.25 deg in view is a guess, the band fixed before the first run
character(len=*), parameter           :: VIEW_PHANTOM     = 'tmp_strategy3D_view_phantom.mrc'
integer,          parameter           :: VIEW_BOX         = 64
integer,          parameter           :: VIEW_NSPACE      = 1000
integer,          parameter           :: VIEW_CELL        = 500
real,             parameter           :: VIEW_LP          = 6.
real,             parameter           :: VIEW_OFF_DEG     = 3.
real,             parameter           :: VIEW_DIR_STEP    = 30.   ! the tilt direction: the first multiple whose truth keeps the cell nearest
real,             parameter           :: VIEW_PSI_DEG     = 17.3
real,             parameter           :: VIEW_SHIFT(2)    = [1.4, -0.6]
real(dp),         parameter           :: VIEW_FLOOR_DEG   = 0.25d0
real(dp),         parameter           :: VIEW_OFF_TOL_DEG = 0.1d0 ! "keeps its 3 deg": within 0.1 deg of the offset
real(dp),         parameter           :: VIEW_SIGMA_RTOL  = 1.d-4
! the pftc keeps a reference to the sigma2 array it is given: module lifetime
real(sp),         allocatable, target :: view_sigma2(:,:), shc_sigma2(:,:)
! the nearest-direction table's grids (c1, d2, c2) and random poses: a few hundred directions show a loop bound, a
! tie or a wrong normal in the gate; the library suite runs the production-sized grids
integer,          parameter           :: TABLE_NDIRS_FAST(3) = [60, 120, 180], TABLE_NPOSES_FAST = 200
integer,          parameter           :: TABLE_NDIRS_LIB(3)  = [500, 1000, 2500], TABLE_NPOSES_LIB = 4000
! The reversed batch starts with one particle per shift range per half, spanning all three states.
! The fast stand-in scores those six. The GPU (test=gpu_route) takes the full batch, as does the nightly stand-in.
integer,          parameter           :: POSE_BATCH = 137, POSE_BATCH_FAST = 6

contains

    subroutine run_all_strategy3D_inplane_tests()
        write(*,'(A)') '**** running all strategy3D in-plane tests ****'
        call test_store_discrete_solution()
        call test_resolve_inplane_e3()
        call test_pose_cont_child_cli()
        call test_cart_refine_derivation()
        call test_key_derivation()
        call test_previous_shift_is_stored_shift()
        call test_previous_inplane_at_poles()
        call test_table_increment_axes()
        call test_map_initialised_refinement()
        call test_rec_observation_mask()
        call test_pass_team_check()
        call test_pass_state_team_sized()
        call test_rec_state_half_stops_on_eo()
        call test_view_recovery()
        call test_refine_shift()
        call test_nearest_direction_table(TABLE_NDIRS_FAST, TABLE_NPOSES_FAST)
        call test_shc_walk_on_rows()
        call test_shc_rows_equal_host(.false.)
        call test_shc_rows_equal_host(.true.)
        call test_search_rows_from_device(.false.)
        call test_search_poses_from_device(POSE_BATCH_FAST, .false.)
        call test_greedy_commits_card_pose()
    end subroutine run_all_strategy3D_inplane_tests

    subroutine run_all_strategy3D_inplane_lib_tests()
        write(*,'(A)') '**** running all strategy3D in-plane library tests ****'
        call test_nearest_direction_table(TABLE_NDIRS_LIB, TABLE_NPOSES_LIB)
    end subroutine run_all_strategy3D_inplane_lib_tests

    subroutine run_search_poses_lib_tests()
        call test_search_poses_from_device(POSE_BATCH, .true.)
    end subroutine run_search_poses_lib_tests

    ! the search's rows and poses from the GPU, beside the stand-in's: outside the fast gate, which compiles no kernel
    subroutine run_search_device_tests()
        call test_search_rows_from_device(.true.)
        call test_search_poses_from_device(POSE_BATCH_FAST, .true.)
    end subroutine run_search_device_tests

    ! the reconstruction's state halves (rec_state_half, also the PCG backend's) take the used particles' half
    ! through get_half: a used particle with eo=-1 stops; a rejected one (state 0) is not looked at
    ! The table of nearest directions gives the direction of the search it stands for, the first of equals: for random
    ! poses, for the directions themselves and their mirrors, on grids of an asymmetric unit; without a table of
    ! these directions the search answers
    subroutine test_nearest_direction_table( ndirs, nposes )
        integer, intent(in) :: ndirs(3), nposes
        character(len=2), parameter :: GROUPS(3) = ['c1', 'd2', 'c2']
        type(sym)  :: se
        type(oris) :: dirs
        type(ori)  :: o
        real       :: euls(3)
        integer    :: ig, i, nother
        write(*,'(A)') 'test_nearest_direction_table'
        call clean_strategy3D
        do ig = 1, size(GROUPS)
            call se%new(GROUPS(ig))
            call dirs%new(ndirs(ig), is_ptcl=.false.)
            call se%build_refspiral(dirs)
            ! no table: the search itself
            call dirs%get_ori(7, o)
            call assert_int(dirs%find_closest_proj(o), closest_direction(dirs, o), 'without a table the search answers; '//GROUPS(ig))
            allocate(s3D%dir_normals(3,ndirs(ig)))
            do i = 1, ndirs(ig)
                s3D%dir_normals(:,i) = dirs%get_normal(i)
            enddo
            nother = 0
            do i = 1, nposes
                call o%rnd_euler
                if( closest_direction(dirs, o) /= dirs%find_closest_proj(o) ) nother = nother + 1
            enddo
            call assert_int(0, nother, 'random poses: the table''s direction is the search''s; '//GROUPS(ig))
            nother = 0
            do i = 1, ndirs(ig)
                call dirs%get_ori(i, o)
                if( closest_direction(dirs, o) /= dirs%find_closest_proj(o) ) nother = nother + 1
                euls = o%get_euler()
                call o%set_euler([euls(1) + 180., 180. - euls(2), 37.])
                if( closest_direction(dirs, o) /= dirs%find_closest_proj(o) ) nother = nother + 1
                call o%set_euler([euls(1), 0., euls(3)])
                if( closest_direction(dirs, o) /= dirs%find_closest_proj(o) ) nother = nother + 1
            enddo
            call assert_int(0, nother, 'the directions, their mirrors and the pole: the table''s direction is the search''s; '//GROUPS(ig))
            ! a table of another grid is not used
            deallocate(s3D%dir_normals)
            allocate(s3D%dir_normals(3,ndirs(ig)+1), source=0.)
            call o%rnd_euler
            call assert_int(dirs%find_closest_proj(o), closest_direction(dirs, o), 'a table of another size is not used; '//GROUPS(ig))
            deallocate(s3D%dir_normals)
            call dirs%kill
        enddo
        call o%kill
        call se%kill
    end subroutine test_nearest_direction_table

    subroutine test_rec_state_half_stops_on_eo()
        class(builder), allocatable, target :: build
        integer,        allocatable         :: selected(:)
        type(halfless_selection) :: child
        write(*,'(A)') 'test_rec_state_half_stops_on_eo'
        allocate(build)
        call make_half_field(build, 0)
        call rec_state_half(build, 1, 0, [1,2,3,4], selected)
        call assert_int(2, size(selected), 'the even half of state 1 without the rejected particle')
        call child%start(name=string('REC_STATE_HALF_EO'))
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'a used particle in no half stops the selection')
        call child%destroy
        call build%spproj%kill
    end subroutine test_rec_state_half_stops_on_eo

    ! four particles, eo [0,1,-1,0]; particle 3 has state state3, the others state 1
    subroutine make_half_field( build, state3 )
        class(builder), target, intent(inout) :: build
        integer,                intent(in)    :: state3
        integer, parameter :: EOS(4) = [0, 1, -1, 0]
        integer :: i
        call build%spproj%os_ptcl3D%new(4, is_ptcl=.true.)
        do i = 1, 4
            call build%spproj%os_ptcl3D%set_state(i, 1)
            call build%spproj%os_ptcl3D%set(i, 'eo', EOS(i))
        enddo
        call build%spproj%os_ptcl3D%set_state(3, state3)
        build%spproj_field => build%spproj%os_ptcl3D
    end subroutine make_half_field

    subroutine select_halfless( self, cline )
        class(halfless_selection), intent(inout) :: self
        class(cmdline),            intent(inout) :: cline
        class(builder), allocatable, target :: build
        integer,        allocatable         :: selected(:)
        allocate(build)
        call make_half_field(build, 1)
        call rec_state_half(build, 1, 0, [1,2,3,4], selected)
    end subroutine select_halfless

    ! a pass's per-thread particle images are sized by the team its regions run, not by nthr_glob
    ! (OpenMP builds only)
    subroutine test_pass_state_team_sized()
        class(parameters), allocatable :: params
        class(builder),    allocatable :: build
        type(image),       allocatable :: ptcl_imgs(:), ptcl_imgs_pad(:)
        integer :: nthr_saved, nteam_saved, i
        logical :: l_omp
        write(*,'(A)') 'test_pass_state_team_sized'
        l_omp = .false.
        !$ l_omp = .true.
        if( .not. l_omp ) return
        nthr_saved  = nthr_glob
        nteam_saved = 1
        !$ nteam_saved = omp_get_max_threads()
        allocate(params, build)
        params%box        = 16
        params%smpd       = 2.
        params%box_crop   = 16
        params%box_croppd = 32
        params%smpd_crop  = 2.
        nthr_glob = 1
        !$ call omp_set_num_threads(2)
        call assert_int(2, pass_team(), 'the pass team is the OpenMP team')
        call alloc_ptcl_imgs(params, build, ptcl_imgs, ptcl_imgs_pad, 2)
        call assert_int(2, size(ptcl_imgs),     'the particle images follow the team, not nthr_glob')
        call assert_int(2, size(ptcl_imgs_pad), 'the padded particle images follow the team, not nthr_glob')
        do i = 1, size(ptcl_imgs)
            call ptcl_imgs(i)%kill
            call ptcl_imgs_pad(i)%kill
        enddo
        deallocate(ptcl_imgs, ptcl_imgs_pad)
        call killimgbatch(build)
        nthr_glob = nthr_saved
        !$ call omp_set_num_threads(nteam_saved)
    end subroutine test_pass_state_team_sized

    ! a team of at most nthr_glob passes; a larger one stops (in a child; OpenMP builds only)
    subroutine test_pass_team_check()
        type(oversized_team_pass) :: child
        integer                   :: nthr_saved, nteam_saved
        logical                   :: l_omp
        write(*,'(A)') 'test_pass_team_check'
        l_omp = .false.
        !$ l_omp = .true.
        if( .not. l_omp ) return
        nthr_saved  = nthr_glob
        nteam_saved = 1
        !$ nteam_saved = omp_get_max_threads()
        nthr_glob = 2
        !$ call omp_set_num_threads(2)
        call check_pass_team('test_pass_team_check')
        !$ call omp_set_num_threads(1)
        call check_pass_team('test_pass_team_check')
        call child%start(name=string('PASS_TEAM_OVERSIZED'))
        call child%await_final_status()
        call assert_int(FORK_STATUS_FAILED, child%status(), 'a pass on a team larger than nthr_glob stops')
        call child%destroy
        nthr_glob = nthr_saved
        !$ call omp_set_num_threads(nteam_saved)
    end subroutine test_pass_team_check

    subroutine run_oversized_team_pass( self, cline )
        class(oversized_team_pass), intent(inout) :: self
        class(cmdline),             intent(inout) :: cline
        nthr_glob = 1
        !$ call omp_set_num_threads(2)
        call check_pass_team('run_oversized_team_pass')
    end subroutine run_oversized_team_pass

    subroutine alloc_state( nrefs )
        integer, intent(in) :: nrefs
        allocate(s3D%proj_space_shift(2,nrefs,1), s3D%proj_space_corrs(nrefs,1), s3D%proj_space_best0(nrefs,1),&
            &s3D%proj_space_inplinds(nrefs,1))
        s3D%proj_space_shift    = 0.
        s3D%proj_space_corrs    = -huge(1.)
        s3D%proj_space_best0    = -huge(1.)
        s3D%proj_space_inplinds = 0
    end subroutine alloc_state

    subroutine test_store_discrete_solution()
        type(strategy3D_srch) :: srch
        write(*,'(A)') 'test_store_discrete_solution'
        call alloc_state(2)
        srch%ithr = 1
        call srch%store_solution(1, 9, 0.25, sh=[0.5, -0.25])
        call assert_int(9, s3D%proj_space_inplinds(1,1), 'integer in-plane index stored')
        call assert_real(0.25, s3D%proj_space_corrs(1,1), 1.e-6, 'score stored')
        call assert_true(all(abs(s3D%proj_space_shift(:,1,1) - [0.5, -0.25]) <= 1.e-6), 'shift stored')
        call clean_strategy3D
    end subroutine test_store_discrete_solution

    subroutine test_resolve_inplane_e3()
        real, parameter :: DANG = 1.25
        write(*,'(A)') 'test_resolve_inplane_e3'
        call assert_real(340., resolve_inplane_e3(17, 17.4, .true.,  .false., DANG), 1.e-5, &
            &'inactive continuous mode keeps the integer grid angle')
        call assert_real(340., resolve_inplane_e3(17, 17.4, .false., .true.,  DANG), 1.e-5, &
            &'an invalid continuous coordinate keeps the integer grid angle')
        call assert_real(339.5, resolve_inplane_e3(17, 17.4, .true.,  .true.,  DANG), 1.e-5, &
            &'an accepted continuous coordinate is converted to e3')
        call assert_real(0., resolve_inplane_e3(1, 1., .true., .true., DANG), 1.e-5, &
            &'the first grid angle maps to e3 = 0 in continuous mode')
    end subroutine test_resolve_inplane_e3

    ! Matcher-only pose options stay with the parent command line.
    subroutine test_pose_cont_child_cli()
        type(cmdline) :: cline, child_cline
        write(*,'(A)') 'test_pose_cont_child_cli'
        call make_ui
        call cline%set('prg', 'refine3D')
        call cline%set('pose_cont', 'yes')
        child_cline = cline
        call strip_refine3D_search_only_args(child_cline)
        call assert_false(child_cline%defined('pose_cont'), 'pose_cont is stripped from the child command line')
        call assert_true(cline%defined('pose_cont'), 'the parent command line keeps pose_cont')
        call child_cline%kill
        call cline%kill
    end subroutine test_pose_cont_child_cli

    subroutine test_cart_refine_derivation()
        class(parameters), allocatable :: params
        type(cmdline) :: cline
        write(*,'(A)') 'test_cart_refine_derivation'
        call cline%set('smpd',    1.5)
        call cline%set('box',     32)
        call cline%set('mskdiam', 36.)
        call cline%set('ctf',     'no')
        call cline%set('objfun',  'cc')
        call cline%set('nthr',    1)
        call cline%set('refine',  'cont')
        allocate(params)
        call params%new(cline)
        call assert_true(params%l_cart_refine .and. .not. params%l_cont_followup, 'refine=cont is a Cartesian pass')
        deallocate(params)
        call cline%set('pose_cont', 'yes')
        allocate(params)
        call params%new(cline)
        call assert_true(params%l_cart_refine .and. params%l_cont_followup, 'refine=cont pose_cont=yes is the follow-up')
        deallocate(params)
        call cline%delete('pose_cont')
        call cline%set('refine', 'shc')
        allocate(params)
        call params%new(cline)
        call assert_false(params%l_cart_refine .or. params%l_cont_followup, 'a discrete mode is not a Cartesian pass')
        deallocate(params)
        call cline%kill
    end subroutine test_cart_refine_derivation

    ! the polar shift map's key: on by default under euclid in a polar mode with shifts, the classic modes
    ! included; the legacy increment prior off under it; zero switches the key off and
    ! gives the legacy prior back, as the stage controllers pass it
    subroutine test_key_derivation()
        class(parameters), allocatable :: params
        type(cmdline)     :: cline
        character(len=12) :: modes(4) = [character(len=12) :: 'shc', 'neigh', 'prob', 'greedy']
        integer           :: i
        write(*,'(A)') 'test_key_derivation'
        call cline%set('smpd',    1.5)
        call cline%set('box',     32)
        call cline%set('mskdiam', 36.)
        call cline%set('ctf',     'no')
        call cline%set('objfun',  'euclid')
        call cline%set('nthr',    1)
        call cline%set('trs',     5.)
        do i = 1, size(modes)
            call cline%set('refine', trim(modes(i)))
            allocate(params)
            call params%new(cline)
            call assert_true(params%l_centring, 'the key centres under refine='//trim(modes(i)))
            call assert_false(params%l_shift_prior, 'no increment prior under the key, refine='//trim(modes(i)))
            deallocate(params)
        enddo
        call cline%set('shift_sigma', 0.)
        allocate(params)
        call params%new(cline)
        call assert_false(params%l_shift_map .or. params%l_centring, 'shift_sigma=0 switches the key off')
        call assert_true(params%l_shift_prior, 'shift_sigma=0 gives the increment prior back')
        deallocate(params)
        call cline%delete('shift_sigma')
        call cline%set('refine', 'cont')
        allocate(params)
        call params%new(cline)
        call assert_false(params%l_centring, 'the Cartesian pass does not centre')
        deallocate(params)
        call cline%kill
    end subroutine test_key_derivation

    ! N10: the matcher takes the shift increment of a search from the project orientation
    ! before and after srch, where it formerly read the search object's previous shift
    ! (s%prev_shvec). That shift is the one stored in the project before the search: both
    ! preparations of the search object (prep4srch, prep4prob) set it from the stored record.
    ! Fixture: a one-particle strategy3D toolbox on a small phantom. Expected value: the
    ! stored shift.
    subroutine test_previous_shift_is_stored_shift()
        character(len=*), parameter :: PHANTOM         = 'tmp_strategy3D_inplane_tester_phantom.mrc'
        real,             parameter :: STORED_SHIFT(2) = [1.25, -0.75]
        type(builder),    target    :: b
        type(parameters), target    :: p
        type(cmdline)         :: cline
        type(strategy3D_srch) :: srch
        type(strategy3D_spec) :: spec
        write(*,'(A)') 'test_previous_shift_is_stored_shift'
        call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec)
        call assert_true(all(srch%prev_shvec == STORED_SHIFT), &
            &'the previous shift of the search object is not the shift stored in the project')
        call assert_true(all(b%spproj_field%get_2Dshift(1) == STORED_SHIFT), &
            &'preparing the search changed the stored shift')
        call srch%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_previous_shift_is_stored_shift

    ! A previous pose at a pole, where set_euler leaves e3 at 0 with the in-plane angle in e1: prep4prob reads its
    ! in-plane index about the previous direction, at both poles of the two-direction grid, and assign_ori measures
    ! the in-plane distance between the discrete cells, the previous angle off the grid by 0.3 steps
    subroutine test_previous_inplane_at_poles()
        character(len=*),  parameter           :: PHANTOM = 'tmp_strategy3D_inplane_tester_phantom.mrc'
        class(builder),    allocatable, target :: b
        class(parameters), allocatable, target :: p
        class(cmdline),    allocatable         :: cline
        type(strategy3D_srch) :: srch
        type(strategy3D_spec) :: spec
        real                  :: euls_ref(3), e3_prev, expected
        integer               :: iproj, nrots, irot_prev, irot_new
        write(*,'(A)') 'test_previous_inplane_at_poles'
        allocate(b, p, cline)
        call one_particle_fixture(PHANTOM, [0., 0.], b, p, cline, srch, spec)
        nrots     = b%pftc%get_nrots()
        irot_prev = 1 + nrots / 5
        irot_new  = irot_prev + nrots / 8
        e3_prev   = 360. - (b%pftc%get_rot(irot_prev) + 0.3 * b%pftc%get_dang())
        do iproj = 1, b%eulspace%get_noris()
            euls_ref = b%eulspace%get_euler(iproj)
            call assert_true(abs(cos(euls_ref(2) * PI / 180.)) > 0.9999999, &
                &'each direction of the two-direction c1 grid is a pole')
            call b%spproj_field%set_euler(1, [euls_ref(1), euls_ref(2), e3_prev])
            call srch%prep4prob
            call assert_int(iproj, srch%prev_proj, 'the previous direction is the pole the pose was stored at')
            call assert_int(irot_prev, srch%prev_roind, 'the previous in-plane index at a pole is the bin of the stored angle')
            call assign_ori(srch, iproj, irot_new, 0.5, [0., 0.])
            expected = abs(b%pftc%get_rot(irot_new) - b%pftc%get_rot(irot_prev))
            expected = min(expected, 360. - expected)
            call assert_real(expected, b%spproj_field%get(1, 'dist_inpl'), 1.e-3, &
                &'at either pole the in-plane distance is the difference of the discrete grid angles')
        enddo
        call srch%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_previous_inplane_at_poles

    ! The committed pose's view refinement (cont_view): a noiseless KB projection of the phantom at R = Rz(psi) T(w) R_cell,
    ! 3 deg off the nearest of 1,000 cells, 17.3 deg in-plane and (1.4, -0.6) px, refined from the cell, its nearest grid
    ! rotation and a zero shift through the candidate solver and the matrix pose commit
    subroutine test_view_recovery()
        character(len=6), parameter :: MODES(2) = [character(len=6) :: 'no', 'lm']
        integer        :: imode
        real(dp)       :: view_err(size(MODES)), total_err(size(MODES)), dir_deg
        integer(int64) :: counts(3)
        write(*,'(A)') 'test_view_recovery'
        do imode = 1, size(MODES)
            call recover(MODES(imode), view_err(imode), total_err(imode), counts, dir_deg)
            write(*,'(A,A6,A,F6.1,A,F8.4,A,F8.4,A,I0,A,I0,A,I0)') '  cont_view=', MODES(imode), ': tilt direction ', &
                &dir_deg, ' deg, view error ', view_err(imode), ' deg, rotation error ', total_err(imode), &
                &' deg; solves ', counts(1), ', sections ', counts(2), ', evaluations ', counts(3)
        enddo
        call assert_true(abs(view_err(1) - real(VIEW_OFF_DEG,dp)) <= VIEW_OFF_TOL_DEG, &
            &'cont_view=no keeps the 3 deg view offset of the drawn cell')
        call assert_true(view_err(2) <= VIEW_FLOOR_DEG, 'cont_view=lm recovers the view to 0.25 deg')
        call del_file(VIEW_PHANTOM)

    contains

        subroutine recover( mode, view_error, total_error, counts, dir_deg )
            use simple_ori_utils,           only: euler2m, m2euler
            use simple_oris,                only: oris
            use simple_ori,                 only: ori
            use simple_projector_pft_batch, only: fproject_polar_batch_opt
            use simple_polarft_calc,        only: vol_pad2ref_pfts_opt
            character(len=*), intent(in)  :: mode
            real(dp),         intent(out) :: view_error, total_error
            integer(int64),   intent(out) :: counts(3)
            real(dp),         intent(out) :: dir_deg
            class(builder),    allocatable, target :: b
            class(parameters), allocatable, target :: p
            complex(sp),       allocatable         :: sections(:,:,:), pft(:,:), sect(:,:), resid(:,:), rot(:,:)
            real(sp),          allocatable         :: hc(:,:), kc(:,:)
            real,              allocatable         :: rmat(:,:,:)
            real(sp),          allocatable         :: contrib(:)
            real(sp),          allocatable         :: wk(:,:)
            type(cmdline)         :: cline
            type(strategy3D_srch) :: srch
            type(strategy3D_spec) :: spec
            type(oris)            :: os_true
            type(ori)             :: o_tmp
            complex(sp)           :: gq(3)
            real(sp)              :: frame_sp(3,3), loc(3)
            real(dp)              :: rcell(3,3), rtrue(3,3), rcomm(3,3), omega(2), x(5), recomp, cosang, xg(5), floss, gloss(5), wsum
            real                  :: euls(3), corr, sh(2), inpl_coord
            integer               :: pftsz, kfromto(2), pdim(3), irot, inpl, k, idir
            logical               :: inpl_valid, evaluated
            type(view_solve)      :: vs
            allocate(b, p)
            call write_view_phantom()
            call cline%set('vol1',      VIEW_PHANTOM)
            call cline%set('mskdiam',   60.)
            call cline%set('smpd',      1.3)
            call cline%set('lp',        VIEW_LP)
            call cline%set('trs',       5.)
            call cline%set('nptcls',    1.)
            call cline%set('nspace',    VIEW_NSPACE)
            call cline%set('ctf',       'no')
            call cline%set('objfun',    'euclid')
            call cline%set('refine',    'prob_neigh')
            call cline%set('mirr_proj', 'no')
            call cline%check
            call b%init_params_and_build_strategy3D_tbox(cline, p)
            call set_bp_range3D(p, b, cline)
            call b%pftc%new(p, p%nspace, [1,1], p%kfromto)
            ! the KB bank of the 1,000 directions and the B-spline references, from the same phantom
            call b%vol%read(p%vols(1))
            call b%vol_pad%new([p%box_croppd, p%box_croppd, p%box_croppd], p%smpd_crop, wthreads=.false.)
            call b%vol%pad_fft(b%vol_pad)
            call b%vol_pad%expand_cmat()
            call vol_pad2ref_pfts_opt(b%pftc, b%vol_pad, b%eulspace, 1, iseven=.true.)
            call b%pftc%memoize_refs
            rmat = b%vol%get_rmat()
            call b%cftc%new(1, p%box, 1)
            call b%cftc%set_ref(1, .true.,  rmat)
            call b%cftc%set_ref(1, .false., rmat)
            allocate(b%pcont)
            call b%pcont%new(b%pftc, b%cftc)
            ! the truth: 3 deg off the cell, tilted about its in-plane axes in the first direction (VIEW_DIR_STEP apart) that
            ! keeps the cell the truth's nearest direction, turned by psi
            rcell = real(b%eulspace%get_mat(VIEW_CELL), dp)
            call os_true%new(1, is_ptcl=.false.)
            do idir = 0, nint(360./VIEW_DIR_STEP) - 1
                dir_deg = real(idir,dp) * real(VIEW_DIR_STEP,dp)
                omega   = real(VIEW_OFF_DEG, dp) * DPI / 180.d0 * [cos(dir_deg*DPI/180.d0), sin(dir_deg*DPI/180.d0)]
                rtrue   = matmul(real(euler2m([0., 0., VIEW_PSI_DEG]), dp), b%pcont%view_frame(rcell, omega))
                call os_true%set_euler(1, m2euler(real(rtrue)))
                call os_true%get_ori(1, o_tmp)
                if( b%eulspace%find_closest_proj(o_tmp) == VIEW_CELL ) exit
            enddo
            call assert_true(b%eulspace%find_closest_proj(o_tmp) == VIEW_CELL, &
                &'view fixture: the drawn cell is the truth''s nearest direction')
            ! the noiseless particle: the KB section at the truth, shifted
            pftsz   = b%pftc%get_pftsz()
            kfromto = b%pftc%get_kfromto()
            pdim    = b%pftc%get_pdim_interp()
            allocate(sections(pftsz,kfromto(1):kfromto(2),1), pft(pdim(1),pdim(2):pdim(3)))
            call fproject_polar_batch_opt(b%vol_pad, os_true, 1, b%pftc, sections, mirr_proj=.false.)
            pft = cmplx(0.,0.,kind=sp)
            pft(:,kfromto(1):kfromto(2)) = sections(:,:,1)
            call shift_half_ring(pftsz, kfromto, p%box, VIEW_SHIFT, pft(:,kfromto(1):kfromto(2)))
            call b%pftc%set_ptcl_pft(1, pft)
            call b%pftc%set_eo(1, .true.)
            call b%pftc%memoize_ptcls
            if( allocated(view_sigma2) ) deallocate(view_sigma2)
            allocate(view_sigma2(p%kfromto(1):p%kfromto(2),2), source=1.0_sp)
            call b%pftc%assign_sigma2_noise(view_sigma2)
            call b%pftc%memoize_sqsum_ptcl(1)
            ! the stored pose is the drawn cell at its nearest grid rotation, no shift
            euls = b%eulspace%get_euler(VIEW_CELL)
            irot = b%pftc%get_roind(360. - VIEW_PSI_DEG)
            euls(3) = 360. - b%pftc%get_rot(irot)
            call b%spproj_field%set_euler(1, euls)
            call b%spproj_field%set_shift(1, [0., 0.])
            call b%spproj_field%set_state(1, 1)
            ! the switch as parameters derive it on the route (the tester's command line names no program)
            p%cont_view   = mode
            p%l_cont_view = trim(mode) /= 'no'
            call prep_strategy3D(p, b)
            spec%iptcl     = 1
            spec%iptcl_map = 1
            call srch%new(p, spec, b)
            srch%ithr = 1
            call srch%prep4prob
            inpl = irot
            corr = 0.5
            sh   = 0.
            if( p%l_cont_view )then
                call srch%refine_extra_pose_continuously(VIEW_CELL, inpl, corr, sh, inpl_coord, inpl_valid, vs)
                call srch%set_view(vs)
            endif
            if( p%l_cont_view )then
                call assign_ori(srch, VIEW_CELL, inpl, corr, sh, inpl_coord, inpl_valid)
            else
                call assign_ori(srch, VIEW_CELL, inpl, corr, sh)
            endif
            call srch%commit_view()
            rcomm  = real(euler2m(b%spproj_field%get_euler(1)), dp)
            cosang = max(-1.d0, min(1.d0, sum(rcomm(3,:)*rtrue(3,:))))
            view_error  = acos(cosang) * 180.d0 / DPI
            cosang = max(-1.d0, min(1.d0, 0.5d0*(sum(rcomm*rtrue) - 1.d0)))
            total_error = acos(cosang) * 180.d0 / DPI
            call b%pcont%get_counts(counts(1), counts(2), counts(3))
            if( p%l_cont_view )then
                ! the committed proj is the grid direction nearest to the committed pose
                call o_tmp%set_euler(m2euler(real(rcomm)))
                call assert_true(nint(b%spproj_field%get(1,'proj')) == b%eulspace%find_closest_proj(o_tmp), &
                    &'cont_view='//trim(mode)//': proj is the grid direction nearest to the committed pose')
                ! the sigma2 residual at the solve's point against an independent recomputation: the section at its
                ! view gathered point by point from the B-spline references, shifted and rotated by hand
                call srch%get_view_solution(vs)
                evaluated = vs%evaluated
                x         = vs%x
                call assert_true(evaluated, 'cont_view='//trim(mode)//': the view solve is valid')
                call assert_true(vs%committed, 'cont_view='//trim(mode)//': the candidate solve improved the starting pose')
                allocate(contrib(kfromto(1):kfromto(2)), sect(pftsz,kfromto(1):kfromto(2)), &
                    &resid(pftsz,kfromto(1):kfromto(2)), rot(pftsz,kfromto(1):kfromto(2)))
                call b%pcont%sigma_contrib(1, 1, .true., rcell, x, contrib)
                frame_sp = real(b%pcont%view_frame(rcell, x(4:5)), sp)
                allocate(hc(kfromto(1):kfromto(2),pftsz), kc(kfromto(1):kfromto(2),pftsz))
                call b%pftc%get_polar_coords(1, hc)
                call b%pftc%get_polar_coords(2, kc)
                do k = kfromto(1), kfromto(2)
                    do irot = 1, pftsz
                        loc = hc(k,irot)*frame_sp(1,:) + kc(k,irot)*frame_sp(2,:)
                        call b%cftc%gather_ref(1, .true., loc, sect(irot,k), gq)
                    enddo
                enddo
                call shift_half_ring(pftsz, kfromto, p%box, real(x(1:2)), sect)
                call rotate_half_ring(pftsz, kfromto(2)-kfromto(1)+1, sect, modulo(nint(x(3))-1, b%pftc%get_nrots())+1, rot)
                resid = rot - pft(:,kfromto(1):kfromto(2))
                recomp = 0.d0
                do k = kfromto(1), kfromto(2)
                    recomp = max(recomp, abs(sum(real(resid(:,k)*conjg(resid(:,k)),dp))/(2.d0*real(pftsz,dp)) - &
                        &real(contrib(k),dp)))
                enddo
                write(*,'(A,ES10.3,A,ES10.3)') '  sigma2 of the final evaluation against its recomputation: max difference ', &
                    &recomp, ' of max ', maxval(abs(contrib))
                call assert_true(recomp <= VIEW_SIGMA_RTOL * maxval(abs(contrib)), &
                    &'cont_view='//trim(mode)//': the sigma2 residual equals its independent recomputation (1e-4)')
                ! the residual is the evaluator's (its shift and rotation conventions): on a grid rotation the loss is nrots times
                ! the weighted per-shell residuals over the particle's weighted power; off the solution, where the residual is
                ! not lost to the single-precision cancellation of a noiseless loss
                xg      = x
                xg(1:2) = xg(1:2) + [0.5d0, -0.3d0]
                xg(3)   = real(modulo(nint(x(3))-1, b%pftc%get_nrots())+1, dp)
                xg(4:5) = xg(4:5) + [0.01d0, -0.01d0]
                call b%pcont%eval(1, xg, floss, gloss)
                call b%pcont%sigma_contrib(1, 1, .true., rcell, xg, contrib)
                call b%pftc%get_sigma2_weights(wk)
                wsum = 0.d0
                do k = kfromto(1), kfromto(2)
                    wsum = wsum + real(wk(k,1),dp) * real(contrib(k),dp)
                enddo
                wsum = real(b%pftc%get_nrots(),dp) * wsum / b%pftc%wsqsum_ptcl_now(1)
                write(*,'(A,ES12.5,A,ES12.5)') '  loss near the solution on a grid rotation ', floss, &
                    &'; nrots x weighted residual over the weighted power ', wsum
                call assert_true(abs(floss - wsum) <= VIEW_SIGMA_RTOL * abs(floss), &
                    &'cont_view='//trim(mode)//': the sigma2 residual is the cost''s residual (1e-4)')
            endif
            call srch%kill
            call clean_strategy3D
            call b%pcont%kill
            deallocate(b%pcont)
            call b%cftc%kill
            call b%vol_pad%kill_expanded
            call b%vol_pad%kill
            call b%pftc%kill
            call b%kill_strategy3D_tbox
            call b%kill_general_tbox
            call os_true%kill
            call o_tmp%kill
            call cline%kill
            if( allocated(view_sigma2) ) deallocate(view_sigma2)
        end subroutine recover

    end subroutine test_view_recovery

    subroutine test_refine_shift()
        character(len=*),              parameter           :: PHANTOM = 'tmp_strategy3D_shift_tester_phantom.mrc'
        real,                          parameter           :: STORED_SHIFT(2) = [1.25, -0.75], INCREMENT(2) = [1.5, -0.8], TRS = 5.
        real,                          parameter           :: SHIFT_TOL = 0.05 ! subpixel tolerance for the local optimizer
        class(builder),                allocatable, target :: b
        class(parameters),             allocatable, target :: p
        class(strategy3D_srch),        allocatable         :: srch
        class(strategy3D_greedy_inpl), allocatable         :: diagnostic
        complex(sp),                   allocatable         :: ref(:,:), ptcl(:,:)
        type(cmdline)         :: cline
        type(strategy3D_spec) :: spec
        real                  :: euler(3)
        integer               :: kfromto(2), pdim(3), pftsz, inpl, k, j
        write(*,'(A)') 'test_refine_shift'
        allocate(b, p, srch, diagnostic)
        call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec, trs=TRS)
        call srch%kill
        call set_fixed_seed(20261217)
        p%refine = 'shift'
        p%maxits_sh = 100
        call prep_strategy3D(p, b)
        kfromto = b%pftc%get_kfromto()
        pdim = b%pftc%get_pdim_interp()
        pftsz = b%pftc%get_pftsz()
        inpl = b%pftc%get_roind(90.)
        allocate(ref(pdim(1),pdim(2):pdim(3)), ptcl(pdim(1),pdim(2):pdim(3)), source=cmplx(0.,0.))
        do k = kfromto(1), kfromto(2)
            do j = 1, pftsz
                ref(j,k) = cmplx(gasdev(), gasdev())
            enddo
        enddo
        euler = b%eulspace%get_euler(1)
        euler(3) = 360. - b%pftc%get_rot(inpl)
        call b%spproj_field%set_euler(1, euler)
        euler = b%spproj_field%get_euler(1)
        call rotate_half_ring(pftsz, kfromto(2)-kfromto(1)+1, ref(:,kfromto(1):kfromto(2)), inpl, &
            &ptcl(:,kfromto(1):kfromto(2)))
        call shift_half_ring(pftsz, kfromto, p%box, INCREMENT, ptcl(:,kfromto(1):kfromto(2)))
        call b%pftc%set_ref_pft(1, ref, iseven=.true.)
        call b%pftc%set_eo(1, .true.)
        call b%pftc%set_ptcl_pft(1, ptcl)
        call b%pftc%memoize_refs
        call b%pftc%memoize_ptcls
        call diagnostic%new(p, spec, b)
        call diagnostic%srch(b%spproj_field, 1)
        call assert_true(all(abs(b%spproj_field%get_2Dshift(1) - STORED_SHIFT - INCREMENT) <= SHIFT_TOL), &
            &'refine=shift recovers the planted shift increment in particle coordinates')
        call assert_true(all(b%spproj_field%get_euler(1) == euler), 'refine=shift preserves the stored Euler angles exactly')
        call assert_int(1, b%spproj_field%get_state(1), 'refine=shift preserves the particle state')
        call diagnostic%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_refine_shift

    ! the 4-blob phantom of simple_pftc_inplane_tester (box 64 at 1.3 A, unmasked)
    subroutine write_view_phantom()
        integer, parameter   :: NB         = 4
        real,    parameter   :: CTRS(3,NB) = reshape([-9.,-5.,3., 7.,8.,-5., 0.,-10.,-8., 5.,-3.,10.], [3,NB])
        real,    parameter   :: SIGS(NB)   = [3.5, 4.0, 3.0, 3.8], AMPS(NB) = [1.0, 0.8, 0.6, 0.5]
        real,    allocatable :: rmat(:,:,:)
        type(image) :: vol
        real        :: ctr, d(3)
        integer     :: i, j, k, ib
        allocate(rmat(VIEW_BOX,VIEW_BOX,VIEW_BOX), source=0.)
        ctr = real(VIEW_BOX)/2. + 1.
        do k = 1, VIEW_BOX
            do j = 1, VIEW_BOX
                do i = 1, VIEW_BOX
                    do ib = 1, NB
                        d = real([i,j,k]) - ctr - CTRS(:,ib)
                        rmat(i,j,k) = rmat(i,j,k) + AMPS(ib) * exp(-sum(d*d) / (2. * SIGS(ib)**2))
                    enddo
                enddo
            enddo
        enddo
        call vol%new([VIEW_BOX,VIEW_BOX,VIEW_BOX], 1.3)
        call vol%set_rmat(rmat, .false.)
        call vol%write(string(VIEW_PHANTOM), del_if_exists=.true.)
        call vol%kill
    end subroutine write_view_phantom

    ! a one-particle strategy3D toolbox on a small phantom (two directions, or nspace), the particle at a stored shift, the
    ! search object prepared for the probabilistic route; trs a shift search's window (none by default)
    subroutine one_particle_fixture( phantom, stored_shift, b, p, cline, srch, spec, trs, objfun, box_crop, mskdiam, nspace )
        character(len=*),           intent(in)    :: phantom
        real,                       intent(in)    :: stored_shift(2)
        type(builder),    target,   intent(inout) :: b
        type(parameters), target,   intent(inout) :: p
        type(cmdline),              intent(inout) :: cline
        type(strategy3D_srch),      intent(inout) :: srch
        type(strategy3D_spec),      intent(inout) :: spec
        real,             optional, intent(in)    :: trs
        character(len=*), optional, intent(in)    :: objfun
        integer,          optional, intent(in)    :: box_crop
        real,             optional, intent(in)    :: mskdiam
        integer,          optional, intent(in)    :: nspace
        integer, parameter   :: BOX = 32
        real,    allocatable :: rmat(:,:,:)
        type(image) :: vol
        integer     :: i, j, k
        allocate(rmat(BOX,BOX,BOX))
        do k = 1, BOX
            do j = 1, BOX
                do i = 1, BOX
                    rmat(i,j,k) = exp(-real((i-14)**2 + (j-18)**2 + (k-16)**2)/18.) + &
                        &0.5*exp(-real((i-20)**2 + (j-13)**2 + (k-19)**2)/12.)
                end do
            end do
        end do
        call vol%new([BOX,BOX,BOX], 1.5)
        call vol%set_rmat(rmat, .false.)
        call vol%write(string(phantom), del_if_exists=.true.)
        call vol%kill
        call cline%set('vol1',    phantom)
        call cline%set('mskdiam', 36.)
        call cline%set('smpd',    1.5)
        call cline%set('lp',      6.)
        call cline%set('nptcls',  1.)
        call cline%set('nspace',  2)
        call cline%set('ctf',     'no')
        call cline%set('objfun',  'cc')
        if( present(objfun) )   call cline%set('objfun',   objfun)
        if( present(trs) )      call cline%set('trs',      trs)
        if( present(box_crop) ) call cline%set('box_crop', box_crop)
        if( present(mskdiam) )  call cline%set('mskdiam',  mskdiam)
        if( present(nspace) )   call cline%set('nspace',   nspace)
        call cline%check
        call b%init_params_and_build_strategy3D_tbox(cline, p)
        call set_bp_range3D(p, b, cline)
        call b%pftc%new(p, p%nspace, [1,1], p%kfromto)
        call b%spproj_field%set_euler(1, [31., 57., 113.])
        call b%spproj_field%set_shift(1, stored_shift)
        call b%spproj_field%set_state(1, 1)
        call prep_strategy3D(p, b)
        spec%iptcl     = 1
        spec%iptcl_map = 1
        call srch%new(p, spec, b)
        srch%ithr = 1
        call srch%prep4prob
    end subroutine one_particle_fixture

    ! The classic climb on a batch's rows, the reference scores the matching device hands the search: it visits the
    ! references of the states that exist in the search order, a score equal to the previous reference's is no
    ! improvement, the first above it ends the walk, and without one every reference is visited. Expected from the
    ! rows and the order alone, for several orders a case
    subroutine test_shc_walk_on_rows()
        character(len=*),       parameter           :: PHANTOM = 'tmp_strategy3D_shc_rows_phantom.mrc'
        integer,                parameter           :: NDIRS = 12, NST = 3, NREFS = NDIRS * NST, NORDERS = 16, PREV_DIR = 5
        integer,                parameter           :: NPLACES = 70, FIRST_PLACE = 17
        integer,                parameter           :: CASE_IMPROVE = 1, CASE_TIE = 2, CASE_NONE = 3, CASE_EMPTY = 4
        real,                   parameter           :: PREV_SCORE = 0.5
        class(builder),         allocatable, target :: b
        class(parameters),      allocatable, target :: p
        class(strategy3D_srch), allocatable         :: srch
        class(strategy3D_shc),  allocatable         :: shc
        type(cmdline)         :: cline
        type(strategy3D_spec) :: spec
        logical               :: visited(NREFS), expected(NREFS), l_better
        integer               :: icase, iorder, nev, win, is, ir, nwrong(5), nfull, nearly
        type(ori)             :: o_start
        write(*,'(A)') 'test_shc_walk_on_rows'
        allocate(b, p, srch)
        call one_particle_fixture(PHANTOM, [0., 0.], b, p, cline, srch, spec, nspace=NDIRS)
        call srch%kill
        ! three states of NDIRS directions, the second without particles; no shift search: the scores are the rows'
        p%nstates   = NST
        p%refine    = 'shc'
        p%l_doshift = .false.
        call b%pftc%kill
        call b%pftc%new(p, NREFS, [1,1], p%kfromto)
        call prep_strategy3D(p, b)
        s3D%state_exists = [.true., .false., .true.]
        ! the particle's row is the batch's last, beyond a tile of 64, the batch not the pass's first: every other
        ! row holds scores that would end a climb at once
        allocate(s3D%row_corrs(NREFS,NPLACES), source=0.95)
        allocate(s3D%row_inpls(NREFS,NPLACES), source=1)
        s3D%row_first  = FIRST_PLACE
        s3D%row_n      = NPLACES
        spec%iptcl_map = FIRST_PLACE + NPLACES - 1
        ! the stored record: state 1 at direction PREV_DIR; every climb starts from it whole
        call b%spproj_field%set_euler(1, b%eulspace%get_euler(PREV_DIR))
        call b%spproj_field%set_shift(1, [0., 0.])
        call b%spproj_field%set_state(1, 1)
        call b%spproj_field%get_ori(1, o_start)
        nwrong = 0
        nfull  = 0
        nearly = 0
        do icase = 1, 4
            do iorder = 1, NORDERS
                call set_fixed_seed(20261220 + 100 * icase + iorder)
                ! every score below the previous reference's, every reference a rotation of its own
                do ir = 1, NREFS
                    s3D%row_corrs(ir,NPLACES) = 0.1 + 0.3 * ran3()
                    s3D%row_inpls(ir,NPLACES) = 1 + mod(7 * ir, b%pftc%get_nrots())
                enddo
                s3D%row_corrs(PREV_DIR,NPLACES) = PREV_SCORE
                select case( icase )
                    case( CASE_IMPROVE )
                        ! three references above the previous one, the highest of them the last
                        s3D%row_corrs([2, 2*NDIRS + 3, 2*NDIRS + 9],NPLACES) = [0.6, 0.7, 0.8]
                    case( CASE_TIE )
                        ! two references at the previous score exactly
                        s3D%row_corrs([3, 2*NDIRS + 4],NPLACES) = PREV_SCORE
                    case( CASE_EMPTY )
                        ! the empty state above everything, one improvement in a state that exists
                        s3D%row_corrs(NDIRS+1:2*NDIRS,NPLACES) = 0.9
                        s3D%row_corrs(2*NDIRS + 6,NPLACES)     = 0.55
                end select
                call b%spproj_field%set_ori(1, o_start)
                allocate(shc)
                call shc%new(p, spec, b)
                call shc%srch(b%spproj_field, 1)
                ! what the rows and the order say
                expected = .false.
                l_better = .false.
                nev      = 0
                do is = 1, NREFS
                    ir = s3D%srch_order(is,1)
                    if( .not. s3D%state_exists((ir - 1) / NDIRS + 1) ) cycle
                    nev          = nev + 1
                    expected(ir) = .true.
                    l_better     = s3D%row_corrs(ir,NPLACES) > PREV_SCORE
                    if( l_better ) exit
                enddo
                win     = maxloc(s3D%row_corrs(:,NPLACES), dim=1, mask=expected)
                visited = s3D%proj_space_corrs(:,1) > -huge(1.) / 2.
                if( shc%s%prev_ref /= PREV_DIR .or. s3D%srch_order(NREFS,1) /= PREV_DIR ) nwrong(1) = nwrong(1) + 1
                if( any(visited .neqv. expected) ) nwrong(2) = nwrong(2) + 1
                if( shc%s%nrefs_eval /= nev .or. shc%s%nbetter /= merge(1, 0, l_better) ) nwrong(3) = nwrong(3) + 1
                if( (b%spproj_field%get_state(1) - 1) * NDIRS + nint(b%spproj_field%get(1, 'proj')) /= win ) nwrong(4) = nwrong(4) + 1
                if( nint(b%spproj_field%get(1, 'inpl')) /= s3D%row_inpls(win,NPLACES) .or.&
                    &b%spproj_field%get(1, 'corr') /= s3D%row_corrs(win,NPLACES) ) nwrong(5) = nwrong(5) + 1
                if( nev == 2 * NDIRS ) nfull = nfull + 1
                if( l_better .and. nev > 1 ) nearly = nearly + 1
                call shc%kill
                deallocate(shc)
            enddo
        enddo
        call assert_int(0, nwrong(1), 'the climb starts from the stored reference and visits it last')
        call assert_int(0, nwrong(2), 'the climb visits the references the order and the rows give, of the states that exist')
        call assert_int(0, nwrong(3), 'the climb counts its evaluations and stops at the first score above the previous')
        call assert_int(0, nwrong(4), 'the climb''s reference is the best visited, the first of equals')
        call assert_int(0, nwrong(5), 'the climb takes its reference''s rotation and score from the row')
        call assert_int(2 * NORDERS, nfull, 'ties and lower scores are no improvement: every reference is visited')
        call assert_true(nearly >= NORDERS, 'the improvements are found after other references in most orders')
        call o_start%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_shc_walk_on_rows

    ! Identical scores give the identical climb: the host's climb on its own scores against the climb on rows that
    ! hold those scores, in the same order, with the shift search after it (l_map: under the polar shift map, on the
    ! Euclidean objective). Fixture: noise references of three states, a particle that is one of them turned and
    ! shifted, stored at another
    subroutine test_shc_rows_equal_host( l_map )
        logical, intent(in) :: l_map
        character(len=*),       parameter           :: PHANTOM = 'tmp_strategy3D_shc_equal_phantom.mrc'
        integer,                parameter           :: NDIRS = 12, NST = 3, NREFS = NDIRS * NST, NORDERS = 4, PREV_DIR = 5
        integer,                parameter           :: NPLACES = 70, FIRST_PLACE = 17
        integer,                parameter           :: TRUE_REF = 2 * NDIRS + 7
        real,                   parameter           :: STORED_SHIFT(2) = [0.75, -0.5], INCREMENT(2) = [1.1, -0.6], TRS = 4.
        class(builder),         allocatable, target :: b
        class(parameters),      allocatable, target :: p
        class(strategy3D_srch), allocatable         :: srch
        class(strategy3D_shc),  allocatable         :: shc
        complex(sp),            allocatable         :: ref(:,:), ptcl(:,:)
        real,                   allocatable         :: vals(:)
        type(cmdline)         :: cline
        type(strategy3D_spec) :: spec
        real                  :: corrs(NREFS,2), pose(7,2)
        integer               :: inpls(NREFS,2), order(NREFS,2), counts(2,2), kfromto(2), pdim(3), pftsz, inpl, k, j, ir, irun, iorder, ndiff(4)
        integer               :: nshifted, nroute
        type(ori)             :: o_start
        write(*,'(A,L1)') 'test_shc_rows_equal_host, under the shift map: ', l_map
        allocate(b, p, srch)
        if( l_map )then
            call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec, trs=TRS, objfun='euclid', nspace=NDIRS)
        else
            call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec, trs=TRS, nspace=NDIRS)
        endif
        call srch%kill
        p%nstates    = NST
        p%refine     = 'shc'
        p%l_centring = l_map
        call b%pftc%kill
        call b%pftc%new(p, NREFS, [1,1], p%kfromto)
        call set_fixed_seed(20261221)
        kfromto = b%pftc%get_kfromto()
        if( l_map )then
            ! white noise: unit sigma2 in both halves
            if( allocated(shc_sigma2) ) deallocate(shc_sigma2)
            allocate(shc_sigma2(kfromto(1):kfromto(2),2), source=1.0_sp)
            call b%pftc%assign_sigma2_noise(shc_sigma2)
        endif
        pdim    = b%pftc%get_pdim_interp()
        pftsz   = b%pftc%get_pftsz()
        inpl    = b%pftc%get_roind(75.)
        allocate(ref(pdim(1),pdim(2):pdim(3)), ptcl(pdim(1),pdim(2):pdim(3)), source=cmplx(0.,0.))
        do ir = 1, NREFS
            do k = kfromto(1), kfromto(2)
                do j = 1, pftsz
                    ref(j,k) = cmplx(gasdev(), gasdev())
                enddo
            enddo
            call b%pftc%set_ref_pft(ir, ref, iseven=.true.)
            if( ir == TRUE_REF )then
                call rotate_half_ring(pftsz, kfromto(2)-kfromto(1)+1, ref(:,kfromto(1):kfromto(2)), inpl, ptcl(:,kfromto(1):kfromto(2)))
                call shift_half_ring(pftsz, kfromto, p%box, INCREMENT, ptcl(:,kfromto(1):kfromto(2)))
            endif
        enddo
        call b%pftc%set_eo(1, .true.)
        call b%pftc%set_ptcl_pft(1, ptcl)
        call b%pftc%memoize_refs
        call b%pftc%memoize_ptcls
        if( l_map ) call setup_shiftmap_srch(p, b)
        call prep_strategy3D(p, b)
        s3D%state_exists = [.true., .false., .true.]
        ! the particle's row is the batch's last, beyond a tile of 64; the other rows would end a climb at once
        allocate(s3D%row_corrs(NREFS,NPLACES), source=huge(1.))
        allocate(s3D%row_inpls(NREFS,NPLACES), source=1)
        spec%iptcl_map = FIRST_PLACE + NPLACES - 1
        allocate(vals(b%pftc%get_nrots()))
        ! the stored record: state 1 at direction PREV_DIR. Every climb starts from it whole, the shift state a
        ! search under the map records included
        call b%spproj_field%set_euler(1, b%eulspace%get_euler(PREV_DIR))
        call b%spproj_field%set_shift(1, STORED_SHIFT)
        call b%spproj_field%set_state(1, 1)
        call b%spproj_field%get_ori(1, o_start)
        ndiff    = 0
        nshifted = 0
        nroute   = 0
        do iorder = 1, NORDERS
            do irun = 1, 2
                s3D%row_n = 0
                if( irun == 2 )then
                    ! the rows are the host's own scores: the best over the rotations and the first rotation that has it
                    do ir = 1, NREFS
                        call b%pftc%gen_objfun_vals(ir, 1, [0., 0.], vals)
                        s3D%row_inpls(ir,NPLACES) = maxloc(vals, dim=1)
                        s3D%row_corrs(ir,NPLACES) = vals(s3D%row_inpls(ir,NPLACES))
                    enddo
                    s3D%row_first = FIRST_PLACE
                    s3D%row_n     = NPLACES
                endif
                call b%spproj_field%set_ori(1, o_start)
                call set_fixed_seed(20261222 + iorder)
                allocate(shc)
                call shc%new(p, spec, b)
                call shc%srch(b%spproj_field, 1)
                corrs(:,irun)  = s3D%proj_space_corrs(:,1)
                inpls(:,irun)  = s3D%proj_space_inplinds(:,1)
                order(:,irun)  = s3D%srch_order(:,1)
                counts(:,irun) = [shc%s%nrefs_eval, shc%s%nbetter]
                ! the first climb scored on the host, the second read the rows; both on the route asked for
                if( (shc%s%has_row() .neqv. (irun == 2)) .or. (shc%s%l_map .neqv. l_map) ) nroute = nroute + 1
                pose(1:3,irun) = b%spproj_field%get_euler(1)
                pose(4:5,irun) = b%spproj_field%get_2Dshift(1)
                pose(6,irun)   = real(b%spproj_field%get_state(1))
                pose(7,irun)   = b%spproj_field%get(1, 'corr')
                call shc%kill
                deallocate(shc)
            enddo
            if( any(order(:,1) /= order(:,2)) ) ndiff(1) = ndiff(1) + 1
            if( any(corrs(:,1) /= corrs(:,2)) .or. any(inpls(:,1) /= inpls(:,2)) ) ndiff(2) = ndiff(2) + 1
            if( any(counts(:,1) /= counts(:,2)) ) ndiff(3) = ndiff(3) + 1
            if( any(pose(:,1) /= pose(:,2)) ) ndiff(4) = ndiff(4) + 1
            if( any(pose(4:5,2) /= STORED_SHIFT) ) nshifted = nshifted + 1
        enddo
        call assert_int(0, nroute, 'the first climb scores on the host, the second reads the rows, with the shift search asked for')
        call assert_int(0, ndiff(1), 'the two climbs walk the same order')
        call assert_int(0, ndiff(2), 'identical rows: the same references visited, with the same scores and rotations')
        call assert_int(0, ndiff(3), 'identical rows: the same counts of evaluations and improvements')
        call assert_int(0, ndiff(4), 'identical rows: the same pose, state, shift and score written, bit for bit')
        call assert_true(nshifted > 0, 'the shift search after the climb moved the stored shift')
        deallocate(ref, ptcl, vals)
        call o_start%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_shc_rows_equal_host

    ! A batch's rows through the pass, from the port's host stand-in and, with l_gpu and a usable GPU, from the
    ! device: two tiles of each half, one of three states empty, the batch in an order that is not the tiles'. Every
    ! row of a state that exists is the host's score of that particle and reference within the dense rows' bound, at
    ! a rotation that has the host's best within it, and the device's rows are the stand-in's within the bound. The
    ! empty state is the second and the third: the second leaves a table that is not the calculator's first references.
    ! Particles the device holds give the rows of the same particles handed over
    subroutine test_search_rows_from_device( l_gpu )
        logical, intent(in) :: l_gpu
        integer,                  parameter           :: NPTCLS = 140, FIRST_PLACE = 17
        class(pftc_planted),      allocatable, target :: fx
        class(matcher_gpu_pass),  allocatable         :: pass
        class(pftc_match_device), allocatable         :: device
        type(oris)              :: os
        type(pftc_planted_spec) :: spec
        type(gpu_device)        :: gpu
        type(gpu_budget),  target      :: budget
        type(gpu_traffic), target      :: traffic
        type(gpu_session), target      :: session
        character(len=:),  allocatable :: message
        real,              allocatable :: standin_rows(:,:), vals(:)
        integer,           allocatable :: pinds(:)
        real(dp) :: dmax, dstand, drot
        integer  :: status, i, np, nother, nrefs, iempty
        write(*,'(A)') 'test_search_rows_from_device'
        spec%msk_crop = 36.
        spec%box_crop = 80
        spec%box      = 96
        spec%nstates  = 3
        spec%ctf      = 'yes '
        spec%kfromto  = [2, 14]
        spec%nspace   = 8
        spec%nptcls   = NPTCLS
        nrefs = spec%nspace * spec%nstates
        allocate(fx, pass)
        call fx%new(spec, 1)
        ! all but the first three particles, the last first
        np    = NPTCLS - 3
        pinds = [(NPTCLS + 1 - i, i=1,np)]
        allocate(vals(fx%calc%get_nrots()), standin_rows(nrefs,np))
        ! the stand-in, its last rows with the third state empty
        do iempty = 2, 3
            allocate(pftc_match_device_host :: device)
            select type( d => device )
                type is( pftc_match_device_host )
                    call d%new(fx%calc, .false.)
            end select
            call fx%calc%adopt_matcher(device)
            call score_batch(iempty)
            call rows_against_host(dmax, drot, nother)
            write(*,'(A,I0,A,2(1X,ES9.2),A,I0)') '    stand-in, state ', iempty, ' empty: score and rotation against the host (nats)',&
                &dmax, drot, '; other rotations ', nother
            call assert_int(FIRST_PLACE, s3D%row_first, 'the rows are the batch''s: its first place')
            call assert_int(np, s3D%row_n, 'the rows are the batch''s: its particles')
            call assert_true(pass%rows_scored == int(iempty - 1, int64) * int(np, int64) * int(2 * spec%nspace, int64),&
                &'the pass counts the pairs it scored')
            call assert_true(dmax <= LOWS_MAX_NATS, 'stand-in: a row is the host''s score of its particle and reference')
            call assert_true(drot <= LOWS_MAX_NATS, 'stand-in: a row''s rotation has the host''s best score')
            call assert_true(all(s3D%row_corrs((iempty-1)*spec%nspace+1:iempty*spec%nspace,:) == 0.),&
                &'stand-in: an empty state''s references get no row')
            standin_rows = s3D%row_corrs(:,1:np)
            call fx%calc%drop_matcher
            call pass%kill
        enddo
        ! the device, the third state empty and then the second
        if( .not. l_gpu )then
            write(*,'(A)') '    the GPU''s rows: test=gpu_route suite=search_device'
        else if( .not. gpu_route_built() )then
            write(*,'(A)') '    the GPU''s rows: skipped, built without MLX'
        else
            call gpu%new
            if( .not. gpu%is_usable() )then
                write(*,'(A)') '    the GPU''s rows: skipped, '//gpu%why_not()
            else
                call traffic%new
                call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
                call session%new(status, message)
                do iempty = 3, 2, -1
                    call make_pftc_match_device(session, budget, traffic, device, status, message)
                    call assert_int(0, status, 'the GPU matching device is made')
                    if( status /= 0 ) exit
                    call fx%calc%adopt_matcher(device)
                    call score_batch(iempty)
                    call rows_against_host(dmax, drot, nother)
                    write(*,'(A,I0,A,2(1X,ES9.2),A,I0)') '    GPU, state ', iempty, ' empty: score and rotation against the host (nats)',&
                        &dmax, drot, '; other rotations ', nother
                    call assert_true(dmax <= LOWS_MAX_NATS, 'GPU: a row is the host''s score of its particle and reference')
                    call assert_true(drot <= LOWS_MAX_NATS, 'GPU: a row''s rotation has the host''s best score within the bound')
                    call assert_true(all(s3D%row_corrs((iempty-1)*spec%nspace+1:iempty*spec%nspace,:) == 0.),&
                        &'GPU: an empty state''s references get no row')
                    if( iempty == 3 )then
                        dstand = maxval(abs(log(real(s3D%row_corrs(1:2*spec%nspace,1:np), dp)) -&
                            &log(real(standin_rows(1:2*spec%nspace,:), dp))))
                        write(*,'(A,ES9.2)') '    GPU against the stand-in, largest difference (nats) ', dstand
                        call assert_true(dstand <= LOWS_MAX_NATS, 'GPU: a row is the reference''s within the dense rows'' bound')
                    else
                        call held_batch_rows
                    endif
                    call fx%calc%drop_matcher
                    call pass%kill
                enddo
                call session%kill
                call budget%kill
            endif
            call gpu%kill
        endif
        call clean_strategy3D
        call fx%kill
        deallocate(fx, pass, vals, standin_rows, pinds)

      contains

        ! the batch scored again on the loaded pass with every particle held on the device, none on the host: its rows
        ! beside those of the terms the host handed over
        subroutine held_batch_rows()
            class(gpu_array), allocatable :: hpft, hctf
            real,             allocatable :: powers(:,:), handed(:,:)
            complex,          allocatable :: pft(:,:)
            integer,          allocatable :: iptcls(:), inpls(:,:)
            real(dp) :: dheld
            integer  :: kf(2), k, iptcl
            kf     = fx%calc%get_kfromto()
            iptcls = [(iptcl, iptcl=1,NPTCLS)]
            handed = s3D%row_corrs(:,1:np)
            inpls  = s3D%row_inpls(:,1:np)
            allocate(powers(kf(2)-kf(1)+1,NPTCLS), pft(fx%calc%get_pftsz(),kf(1):kf(2)))
            do iptcl = 1, NPTCLS
                call fx%calc%get_ptcl_pft(iptcl, pft)
                do k = kf(1), kf(2)
                    powers(k-kf(1)+1,iptcl) = sum(real(pft(:,k) * conjg(pft(:,k))))
                enddo
            enddo
            call fx%calc%match_hold(NPTCLS, iptcls, hpft, hctf)
            call fx%calc%set_ptcls_held(NPTCLS, iptcls, powers, hpft, hctf, kf(2) - kf(1) + 1)
            s3D%row_corrs = 0.
            call pass%score_rows(fx%p, fx%calc, os, pinds, FIRST_PLACE)
            dheld = maxval(abs(log(real(max(s3D%row_corrs(:,1:np), tiny(1.)), dp)) - log(real(max(handed, tiny(1.)), dp))))
            write(*,'(A,ES9.2,A,I0)') '    GPU, held particles against the same handed over: largest difference (nats) ', dheld,&
                &'; other rotations ', count(s3D%row_inpls(:,1:np) /= inpls)
            call assert_true(dheld <= LOWS_MAX_NATS, 'GPU: held particles give the rows of the same particles handed over')
            call hpft%kill
            call hctf%kill
        end subroutine held_batch_rows

        ! the batch's rows through the pass on the adopted device, state iempty of the three without particles
        subroutine score_batch( iempty )
            integer, intent(in) :: iempty
            call clean_strategy3D
            allocate(s3D%state_exists(spec%nstates), source=.true.)
            s3D%state_exists(iempty) = .false.
            pass%l_rows = .true.
            call pass%load_rows(fx%p, fx%calc, np)
            call assert_true(pass%l_rows, 'the device takes the search''s references')
            call pass%score_rows(fx%p, fx%calc, os, pinds, FIRST_PLACE)
        end subroutine score_batch

        ! the rows of the states that exist beside the host's scores: the largest difference of a score and of the
        ! host's score at the row's rotation from the host's best, in nats; the rows at another rotation than the
        ! host's first best
        subroutine rows_against_host( dscore, dinpl, nrot_other )
            real(dp), intent(out) :: dscore, dinpl
            integer,  intent(out) :: nrot_other
            integer :: j, ir, ihost
            dscore     = 0._dp
            dinpl      = 0._dp
            nrot_other = 0
            do j = 1, np
                do ir = 1, nrefs
                    if( .not. s3D%state_exists((ir - 1) / spec%nspace + 1) ) cycle
                    call fx%calc%gen_objfun_vals(ir, pinds(j), [0., 0.], vals)
                    ihost  = maxloc(vals, dim=1)
                    dscore = max(dscore, abs(log(real(s3D%row_corrs(ir,j), dp)) - log(real(vals(ihost), dp))))
                    dinpl  = max(dinpl, log(real(vals(ihost), dp)) - log(real(vals(s3D%row_inpls(ir,j)), dp)))
                    if( s3D%row_inpls(ir,j) /= ihost ) nrot_other = nrot_other + 1
                enddo
            enddo
        end subroutine rows_against_host

    end subroutine test_search_rows_from_device

    ! The poses of an exhaustive search with shifts, from the card: planted particles of three states and both halves,
    ! in batches of no order, each particle under one of the three shift ranges of the search (never centred, a wide
    ! width, a narrow one). Every pose's score is the host's at that reference, rotation and shift, and no worse than
    ! the host's best at the stored shift; every particle finds its planted reference. Within the window every planted
    ! pose is found, scored no better than the pose by more than FIT_NATS; on the wider disk, whose screen reads half
    ! the band, all but one in eight. Then the search over a list a particle: no pose lies outside its particle's
    ! list, a list that holds the planted reference finds it and one that holds every other reference does not. Last
    ! the same references loaded as the classes of a 2D search of poses, one state of them all: every particle finds
    ! its planted reference there too. The stand-in first, on nstand particles, then with l_gpu the device
    subroutine test_search_poses_from_device( nstand, l_gpu )
        integer, intent(in) :: nstand
        logical, intent(in) :: l_gpu
        integer,                  parameter           :: NPTCLS = POSE_BATCH + 3, FIRST_PLACE = 17
        real(dp),                 parameter           :: FIT_NATS = 3.e-3_dp
        class(pftc_planted),      allocatable, target :: fx
        class(matcher_gpu_pass),  allocatable         :: pass
        class(pftc_match_device), allocatable         :: device
        type(oris)              :: os
        type(pftc_planted_spec) :: spec
        type(gpu_device)        :: gpu
        type(gpu_budget),  target      :: budget
        type(gpu_traffic), target      :: traffic
        type(gpu_session), target      :: session
        character(len=:),  allocatable :: message
        real,              allocatable :: vals(:)
        integer,           allocatable :: pinds(:)
        integer :: status, i
        write(*,'(A)') 'test_search_poses_from_device'
        spec%msk_crop = 36.
        spec%box_crop = 80
        spec%box      = 96
        spec%nstates  = 3
        spec%ctf      = 'yes '
        spec%kfromto  = [2, 14]
        spec%nspace   = 8
        spec%nptcls   = NPTCLS
        spec%noise    = 0.5
        allocate(fx, pass)
        call fx%new(spec, 1)
        call os%new(NPTCLS, is_ptcl=.true.)
        do i = 1, NPTCLS
            select case( mod(i,3) )
                case(0)
                    call os%set(i, 'shsig', -1.)
                case(1)
                    call os%set(i, 'shsig', spec%trs)
                case default
                    call os%set(i, 'shsig', 0.1 * spec%trs)
            end select
        enddo
        pinds = [(NPTCLS + 1 - i, i=1,POSE_BATCH)]
        allocate(vals(fx%calc%get_nrots()))
        allocate(pftc_match_device_host :: device)
        select type( d => device )
            type is( pftc_match_device_host )
                call d%new(fx%calc, .false.)
        end select
        call check_poses('stand-in', pinds(:nstand))
        if( .not. l_gpu )then
            write(*,'(A)') '    the GPU''s poses: test=gpu_route suite=search_device'
        else if( .not. gpu_route_built() )then
            write(*,'(A)') '    the GPU''s poses: skipped, built without MLX'
        else
            call gpu%new
            if( .not. gpu%is_usable() )then
                write(*,'(A)') '    the GPU''s poses: skipped, '//gpu%why_not()
            else
                call traffic%new
                call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
                call session%new(status, message)
                call make_pftc_match_device(session, budget, traffic, device, status, message)
                call assert_int(0, status, 'the GPU matching device is made')
                if( status == 0 ) call check_poses('GPU', pinds)
                call session%kill
                call budget%kill
            endif
            call gpu%kill
        endif
        call clean_strategy3D
        call os%kill
        call fx%kill
        deallocate(fx, pass, vals, pinds)

      contains

        ! the batch searched on the device in hand, and every pose beside the host's scores and the planted pose
        subroutine check_poses( who, batch )
            character(len=*), intent(in) :: who
            integer,          intent(in) :: batch(:)
            logical, allocatable :: norow(:,:)
            real,    allocatable :: widths(:)
            real(dp) :: dscore, dstored, dwindow, dshift, score, truth
            real     :: sh(2)
            integer  :: j, iptcl, nref, ndisk, nlost, np, nout, nplanted, nother, nwidth, nlists, ncls_saved
            np = size(batch)
            call fx%calc%adopt_matcher(device)
            call clean_strategy3D
            allocate(s3D%state_exists(spec%nstates), source=.true.)
            pass%l_rows  = .true.
            pass%l_poses = .true.
            call pass%load_rows(fx%p, fx%calc, np)
            call assert_true(pass%l_poses, who//': the device takes the search''s references')
            call pass%score_rows(fx%p, fx%calc, os, batch, FIRST_PLACE)
            call assert_int(FIRST_PLACE, s3D%row_first, who//': the poses are the batch''s: its first place')
            call assert_int(np, s3D%row_n, who//': the poses are the batch''s: its particles')
            dscore  = 0._dp
            dstored = 0._dp
            dwindow = 0._dp
            dshift  = 0._dp
            nref    = 0
            ndisk   = 0
            nlost   = 0
            do j = 1, np
                iptcl = batch(j)
                sh    = shift_ptcl2ref(s3D%pose_shs(:,j), fx%calc%get_rot(s3D%pose_inpls(j)))
                call fx%calc%gen_objfun_vals(s3D%pose_refs(j), iptcl, sh, vals)
                score  = log(real(vals(s3D%pose_inpls(j)), dp))
                dscore = max(dscore, abs(log(real(s3D%pose_corrs(j), dp)) - score))
                call fx%calc%gen_objfun_vals(s3D%pose_refs(j), iptcl, [0., 0.], vals)
                dstored = max(dstored, log(real(maxval(vals), dp)) - score)
                call fx%calc%gen_objfun_vals(fx%true_ref(iptcl), iptcl, fx%true_shift(:,iptcl), vals)
                truth  = log(real(vals(fx%true_rot(iptcl)), dp))
                if( s3D%pose_refs(j) == fx%true_ref(iptcl) ) nref = nref + 1
                if( mod(iptcl,3) == 2 )then
                    dwindow = max(dwindow, truth - score)
                    dshift  = max(dshift, real(norm2(sh - fx%true_shift(:,iptcl)), dp))
                else
                    ndisk = ndisk + 1
                    if( truth - score > FIT_NATS ) nlost = nlost + 1
                endif
            enddo
            write(*,'(A,3(1X,ES9.2),A,F6.3,A,I0,A,I0)') '    '//who//': score, stored shift and planted pose in the window (nats)',&
                &dscore, dstored, dwindow, '; its shift within ', dshift, ' px; planted poses lost on the disk ', nlost, ' of ', ndisk
            call assert_true(dscore <= LOWS_MAX_NATS, who//': a pose''s score is the host''s at that pose')
            call assert_true(dstored <= LOWS_MAX_NATS, who//': no pose is worse than its reference''s best at the stored shift')
            call assert_true(nref == np, who//': every particle finds its planted reference')
            call assert_true(dwindow <= FIT_NATS, who//': in the window no planted pose scores better than the pose found')
            call assert_true(dshift <= 0.5_dp, who//': in the window the planted shift is found')
            call assert_true(8 * nlost <= ndisk, who//': on the disk all but one planted pose in eight is found')
            ! the lists: a particle of odd label has its planted reference and the next one, one of even label every
            ! reference but the planted one
            allocate(norow(size(pass%row_irefs),np), widths(np))
            do j = 1, np
                iptcl = batch(j)
                if( mod(iptcl,2) == 1 )then
                    norow(:,j) = .true.
                    norow(fx%true_ref(iptcl),j) = .false.
                    norow(mod(fx%true_ref(iptcl), size(pass%row_irefs)) + 1,j) = .false.
                else
                    norow(:,j) = .false.
                    norow(fx%true_ref(iptcl),j) = .true.
                endif
            enddo
            call pass%score_rows(fx%p, fx%calc, os, batch, FIRST_PLACE, norow, widths)
            dscore = 0._dp
            nout = 0; nplanted = 0; nother = 0; nwidth = 0; nlists = 0
            do j = 1, np
                iptcl = batch(j)
                if( norow(s3D%pose_refs(j),j) ) nout = nout + 1
                sh = shift_ptcl2ref(s3D%pose_shs(:,j), fx%calc%get_rot(s3D%pose_inpls(j)))
                call fx%calc%gen_objfun_vals(s3D%pose_refs(j), iptcl, sh, vals)
                dscore = max(dscore, abs(log(real(s3D%pose_corrs(j), dp)) - log(real(vals(s3D%pose_inpls(j)), dp))))
                if( mod(iptcl,2) == 1 )then
                    nlists = nlists + 1
                    if( s3D%pose_refs(j) == fx%true_ref(iptcl) ) nplanted = nplanted + 1
                else
                    if( s3D%pose_refs(j) /= fx%true_ref(iptcl) ) nother = nother + 1
                endif
                ! a kept pair carries its shift's width; the stored shift none
                if( (widths(j) < 0.) .neqv. all(s3D%pose_shs(:,j) == 0.) ) nwidth = nwidth + 1
            enddo
            call assert_int(0, nout, who//': no pose of a search over lists lies outside its particle''s list')
            call assert_int(nlists, nplanted, who//': a list that holds the planted reference finds it')
            call assert_int(np - nlists, nother, who//': a list without the planted reference gives another')
            call assert_true(dscore <= LOWS_MAX_NATS, who//': a list''s pose is scored as the host scores that pose')
            call assert_int(0, nwidth, who//': a refined pose comes with its shift''s width, a stored shift without')
            call assert_true(any(widths >= 0.), who//': the lists'' search refined a shift')
            deallocate(norow, widths)
            ! the references as the classes of a 2D search of poses
            ncls_saved = fx%p%ncls
            fx%p%ncls  = spec%nstates * spec%nspace
            call pass%load_poses2D(fx%p, fx%calc, np)
            call assert_true(pass%l_poses, who//': the device takes the classes of a 2D search of poses')
            call pass%score_rows(fx%p, fx%calc, os, batch, FIRST_PLACE)
            dscore = 0._dp
            nref   = 0
            do j = 1, np
                iptcl = batch(j)
                sh    = shift_ptcl2ref(s3D%pose_shs(:,j), fx%calc%get_rot(s3D%pose_inpls(j)))
                call fx%calc%gen_objfun_vals(s3D%pose_refs(j), iptcl, sh, vals)
                dscore = max(dscore, abs(log(real(s3D%pose_corrs(j), dp)) - log(real(vals(s3D%pose_inpls(j)), dp))))
                if( s3D%pose_refs(j) == fx%true_ref(iptcl) ) nref = nref + 1
            enddo
            call assert_true(nref == np, who//': every particle finds its planted reference among the classes')
            call assert_true(dscore <= LOWS_MAX_NATS, who//': a class''s pose is scored as the host scores that pose')
            call assert_true(any(s3D%pose_shs(:,1:np) /= 0.), who//': the search over the classes refined a shift')
            fx%p%ncls = ncls_saved
            call fx%calc%drop_matcher
            call pass%kill
        end subroutine check_poses

    end subroutine test_search_poses_from_device

    ! The exhaustive search commits the pose the card found, the particle the batch's second: its direction and its
    ! shift about the stored one. The pose carries no prior width: a particle not yet centred stays so, a width of
    ! before is kept, and a move to the bound of what was searched leaves that radius
    subroutine test_greedy_commits_card_pose()
        character(len=*),         parameter           :: PHANTOM = 'tmp_strategy3D_greedy_pose_phantom.mrc'
        integer,                  parameter           :: NDIRS = 12, POSE_REF = 7, POSE_INPL = 5, FIRST_PLACE = 17
        real,                     parameter           :: TRS = 5., STORED_SHIFT(2) = [1.25, -0.75], MOVE(2) = [0.5, -1.]
        class(builder),           allocatable, target :: b
        class(parameters),        allocatable, target :: p
        class(strategy3D_srch),   allocatable         :: srch
        class(strategy3D_greedy), allocatable         :: greedy
        type(cmdline)         :: cline
        type(strategy3D_spec) :: spec
        type(ori)             :: o_start
        real                  :: width(3), left(3), sh(2), euls(3)
        integer               :: icase
        write(*,'(A)') 'test_greedy_commits_card_pose'
        call set_fixed_seed(20261223)
        allocate(b, p, srch)
        call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec, trs=TRS, nspace=NDIRS)
        call srch%kill
        p%refine      = 'greedy'
        p%shift_sigma = 3.
        call prep_strategy3D(p, b)
        allocate(s3D%pose_refs(2), s3D%pose_inpls(2), source=1)
        allocate(s3D%pose_corrs(2), s3D%pose_shs(2,2), source=0.)
        s3D%row_first      = FIRST_PLACE
        s3D%row_n          = 2
        spec%iptcl_map     = FIRST_PLACE + 1
        s3D%pose_refs(2)   = POSE_REF
        s3D%pose_inpls(2)  = POSE_INPL
        s3D%pose_corrs(2)  = 0.5
        call b%spproj_field%get_ori(1, o_start)
        width = [-1., 0.4, 0.4]
        left  = [-1., 0.4, TRS]
        do icase = 1, 3
            call b%spproj_field%set_ori(1, o_start)
            call b%spproj_field%set(1, 'shsig', width(icase))
            s3D%pose_shs(:,2) = merge([TRS, 0.], MOVE, icase == 3)
            allocate(greedy)
            call greedy%new(p, spec, b)
            call greedy%srch(b%spproj_field, 1)
            sh   = b%spproj_field%get_2Dshift(1)
            euls = b%spproj_field%get_euler(1)
            call assert_real(0., norm2(sh - STORED_SHIFT - s3D%pose_shs(:,2)), 1.e-4, 'the card''s shift is added to the stored one')
            call assert_real(0., maxval(abs(euls(1:2) - [b%eulspace%e1get(POSE_REF), b%eulspace%e2get(POSE_REF)])), 1.e-3,&
                &'the card''s direction is committed')
            call assert_real(left(icase), b%spproj_field%get(1, 'shsig'), 1.e-6, 'the particle keeps its centring state')
            call greedy%kill
            deallocate(greedy)
        enddo
        call o_start%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
        deallocate(b, p, srch)
    end subroutine test_greedy_commits_card_pose

    ! a half ring shifted by s with the calculator's phase (shift_args), as a particle at shift s
    pure subroutine shift_half_ring( pftsz, kfromto, box, s, pft )
        integer,     intent(in)    :: pftsz, kfromto(2), box
        real,        intent(in)    :: s(2)
        complex(sp), intent(inout) :: pft(pftsz,kfromto(1):kfromto(2))
        real(dp) :: ax(pftsz,kfromto(1):kfromto(2)), ay(pftsz,kfromto(1):kfromto(2))
        call shift_args(pftsz, kfromto, box, ax, ay)
        pft = pft * cmplx(cos(ax * s(1) + ay * s(2)), sin(ax * s(1) + ay * s(2)), kind=sp)
    end subroutine shift_half_ring

    ! One convention for the table's increments: every increment is in the particle's axes. The window
    ! path writes minimize(sh_rot=.true.), the optimizer's shift rotated from the reference's axes at the rotation it
    ! was found at; the map path writes the drawn cell rotated the same way; the consumer adds the increment to the
    ! stored shift unconverted
    subroutine test_table_increment_axes()
        character(len=*), parameter   :: PHANTOM = 'tmp_strategy3D_inplane_tester_phantom.mrc'
        real,             parameter   :: STORED_SHIFT(2) = [1.25, -0.75], S_TRUE(2) = [1.5, -2.0], TRS = 5.
        type(builder),    target      :: b
        type(parameters), target      :: p
        complex(sp),      allocatable :: ref(:,:), ptcl(:,:)
        type(cmdline)          :: cline
        type(strategy3D_srch)  :: srch
        type(strategy3D_spec)  :: spec
        type(pftc_shsrch_grad) :: grad_native, grad_ref
        real                   :: lims(2,2), cxy_native(3), cxy_ref(3), euler(3), shvec(2), u(2)
        integer                :: irot_n, irot_r, nrots, inpl, nchecked, pdim(3), kfromto(2), pftsz, k, pp
        write(*,'(A)') 'test_table_increment_axes'
        call set_fixed_seed(20261031)
        call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec)
        nrots   = b%pftc%get_nrots()
        pftsz   = b%pftc%get_pftsz()
        kfromto = b%pftc%get_kfromto()
        pdim    = b%pftc%get_pdim_interp()
        ! a white reference on the band; the particle is that reference rotated, then shifted by S_TRUE about its own axes
        allocate(ref(pdim(1),pdim(2):pdim(3)), ptcl(pdim(1),pdim(2):pdim(3)), source=cmplx(0.,0.))
        do k = kfromto(1), kfromto(2)
            do pp = 1, pftsz
                ref(pp,k) = cmplx(gasdev(), gasdev())
            enddo
        enddo
        call b%pftc%set_ref_pft(1, ref, iseven=.true.)
        call b%pftc%set_eo(1, .true.)
        call b%pftc%memoize_refs
        lims(:,1) = -TRS
        lims(:,2) =  TRS
        call grad_native%new_alternating(b, lims, lims_init=lims, maxits=100, coarse_init=.true.)
        call grad_ref%new_alternating(b, lims, lims_init=lims, maxits=100, coarse_init=.true.)
        nchecked = 0
        do inpl = 1, nrots, max(1, nrots / 5)
            call rotate_half_ring(pftsz, kfromto(2)-kfromto(1)+1, ref(:,kfromto(1):kfromto(2)), inpl, ptcl(:,kfromto(1):kfromto(2)))
            call shift_half_ring(pftsz, kfromto, p%box, S_TRUE, ptcl(:,kfromto(1):kfromto(2)))
            call b%pftc%set_ptcl_pft(1, ptcl)
            call b%pftc%memoize_ptcls
            irot_n = inpl
            irot_r = inpl
            call grad_native%set_indices(1, 1)
            cxy_native = grad_native%minimize(irot=irot_n, sh_rot=.true.)
            call grad_ref%set_indices(1, 1)
            cxy_ref    = grad_ref%minimize(irot=irot_r, sh_rot=.false.)
            call assert_true(irot_n > 0 .and. irot_r > 0, 'the shift search found a better pose than the start')
            if( irot_n < 1 .or. irot_r < 1 ) cycle
            if( irot_n /= irot_r ) cycle
            nchecked = nchecked + 1
            call assert_true(abs(norm2(cxy_ref(2:3)) - norm2(S_TRUE)) <= 0.1, 'the shift search recovers the shift''s magnitude')
            u = shift_ref2ptcl(cxy_ref(2:3), b%pftc%get_rot(irot_r))
            call assert_true(all(abs(cxy_native(2:3) - u) <= 1.e-4), 'the window path''s table increment is the optimizer''s shift rotated into the particle''s axes')
            call candidate_pose(srch, 1, irot_n, cxy_native(2:3), euler, shvec)
            call assert_true(all(abs(shvec - (STORED_SHIFT + cxy_native(2:3))) <= 1.e-5), 'the consumer adds the native increment to the stored shift unconverted')
        enddo
        call assert_true(nchecked >= 3, 'the two searches agreed on the rotation at three starts or more')
        call grad_native%kill
        call grad_ref%kill
        call srch%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_table_increment_axes

    ! The map-initialised refinement (the window map's mode, then the L-BFGS from its cell in a box of
    ! one map step about it, minimize_in_cell) reaches the lattice-initialised search's optimum on the
    ! white-reference fixture, at the same rotation; the calls of the fills (shiftmap_srch), under euclid
    subroutine test_map_initialised_refinement()
        character(len=*), parameter           :: PHANTOM = 'tmp_strategy3D_inplane_tester_phantom.mrc'
        real,             parameter           :: STORED_SHIFT(2) = [0., 0.], S_TRUE(2) = [1.5, -2.0], TRS = 5.
        real(dp),         parameter           :: TEMP = 1.d-3 ! cold: the mode is the data's peak on a noise-free particle
        type(builder),    target              :: b
        type(parameters), target              :: p
        complex(sp),      allocatable         :: ref(:,:), ptcl(:,:)
        real,             allocatable, target :: sigma2(:,:)
        type(cmdline)          :: cline
        type(strategy3D_srch)  :: srch
        type(strategy3D_spec)  :: spec
        type(pftc_shsrch_grad) :: grad_lattice, grad_map
        real                   :: lims(2,2), cxy_l(3), cxy_m(3), xy_cell(2), step, loss
        real(dp)               :: prior_w
        integer                :: irot_l, irot_m, nrots, inpl, nchecked, pdim(3), kfromto(2), pftsz, k, pp, k_joint_inpl_screen, irho, ialpha
        logical                :: l_cont_refined
        write(*,'(A)') 'test_map_initialised_refinement'
        call set_fixed_seed(20261101)
        call one_particle_fixture(PHANTOM, STORED_SHIFT, b, p, cline, srch, spec, objfun='euclid')
        nrots   = b%pftc%get_nrots()
        pftsz   = b%pftc%get_pftsz()
        kfromto = b%pftc%get_kfromto()
        pdim    = b%pftc%get_pdim_interp()
        allocate(ref(pdim(1),pdim(2):pdim(3)), ptcl(pdim(1),pdim(2):pdim(3)), source=cmplx(0.,0.))
        do k = kfromto(1), kfromto(2)
            do pp = 1, pftsz
                ref(pp,k) = cmplx(gasdev(), gasdev())
            enddo
        enddo
        call b%pftc%set_ref_pft(1, ref, iseven=.true.)
        call b%pftc%set_eo(1, .true.)
        call b%pftc%memoize_refs
        lims(:,1) = -TRS
        lims(:,2) =  TRS
        ! white noise: unit sigma2 in both halves (production reads them from the sigma2 store)
        allocate(sigma2(kfromto(1):kfromto(2),2), source=1.)
        call b%pftc%assign_sigma2_noise(sigma2)
        call grad_lattice%new_alternating(b, lims, lims_init=lims, maxits=100, coarse_init=.true.)
        call grad_map%new_alternating(b, lims, lims_init=lims, maxits=100, coarse_init=.true.)
        call b%pftc%setup_shiftmaps(3.d0, real(TRS, dp), real(TRS, dp), prior_w, k_joint_inpl_screen)
        step = real(norm2(b%pftc%shiftmap_shift(SHIFTMAP_WINDOW, 2, 1) - b%pftc%shiftmap_shift(SHIFTMAP_WINDOW, 1, 1)))
        nchecked = 0
        do inpl = 1, nrots, max(1, nrots / 5)
            call rotate_half_ring(pftsz, kfromto(2)-kfromto(1)+1, ref(:,kfromto(1):kfromto(2)), inpl, ptcl(:,kfromto(1):kfromto(2)))
            call shift_half_ring(pftsz, kfromto, p%box, S_TRUE, ptcl(:,kfromto(1):kfromto(2)))
            call b%pftc%set_ptcl_pft(1, ptcl)
            call b%pftc%memoize_ptcls
            irot_l = inpl
            call grad_lattice%set_indices(1, 1)
            cxy_l = grad_lattice%minimize(irot=irot_l, sh_rot=.true.)
            call b%pftc%gen_shiftmap(SHIFTMAP_WINDOW, 1, 1)
            call b%pftc%shiftmap_mode(SHIFTMAP_WINDOW, TEMP, prior_w, irot_m, irho, ialpha, loss)
            xy_cell = real(b%pftc%shiftmap_shift(SHIFTMAP_WINDOW, irho, ialpha))
            call grad_map%set_indices(1, 1)
            call grad_map%minimize_in_cell(irot_m, xy_cell, step, cxy_m, l_cont_refined)
            call assert_true(irot_l > 0, 'the lattice-initialised search found a better pose than the start')
            call assert_true(l_cont_refined, 'the map-initialised refinement beat the origin')
            if( irot_l < 1 ) cycle
            nchecked = nchecked + 1
            call assert_true(abs(norm2(cxy_m(2:3)) - norm2(S_TRUE)) <= 0.15, 'the map-initialised refinement recovers the shift''s magnitude')
            call assert_true(all(abs(cxy_m(2:3) - cxy_l(2:3)) <= 0.15), 'the map-initialised refinement reaches the lattice-initialised optimum')
            call assert_true(irot_m == irot_l, 'the two starts agree on the rotation')
        enddo
        call assert_true(nchecked >= 3, 'the identity held at three starts or more')
        call grad_lattice%kill
        call grad_map%kill
        call srch%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)
    end subroutine test_map_initialised_refinement

    ! A reconstruction observation is the same whether its record is kept or the particle is read
    ! again. The search preparation of a particle on the disk normalises it under the box's mask and notes the choice
    ! (note_obs_mask); its record (the prepared transform's unshifted crop) equals the reread through
    ! prep_rec_observation_ptcl, which the ordinary mask would not give (an off-centred Gaussian on a structured
    ! background); a particle in its window notes the ordinary mask
    subroutine test_rec_observation_mask()
        character(len=*), parameter   :: PHANTOM = 'tmp_strategy3D_inplane_tester_phantom.mrc'
        type(builder),    target      :: b
        type(parameters), target      :: p
        real,             allocatable :: rmat(:,:,:), a(:,:,:), c(:,:,:)
        type(cmdline)         :: cline
        type(strategy3D_srch) :: srch
        type(strategy3D_spec) :: spec
        type(image)           :: raw, work, out, out_pd, rec, obs, obs_l
        real                  :: d_box, d_lmsk, scale
        integer               :: i, j
        write(*,'(A)') 'test_rec_observation_mask'
        call one_particle_fixture(PHANTOM, [0., 0.], b, p, cline, srch, spec, trs=3., objfun='euclid', box_crop=28, mskdiam=18.)
        call assert_true(allocated(b%lmsk_box), 'the key builds the box''s mask')
        call assert_true(count(b%lmsk_box) > count(b%lmsk), 'the box''s mask is wider than the molecular one')
        call assert_false(b%obs_on_box(1), 'without a preparation the ordinary mask')
        ! the stack record the preparation reads the CTF parameters from
        call b%spproj_field%set(1, 'stkind', 1)
        call b%spproj_field%set(1, 'indstk', 1)
        call b%spproj%os_stk%new(1, is_ptcl=.false.)
        call b%spproj%os_stk%set(1, 'nptcls_stk', 1)
        call b%spproj%os_stk%set(1, 'smpd',       p%smpd)
        call b%spproj%os_stk%set(1, 'ctf',        'no')
        call b%spproj%os_stk%set(1, 'kv',         300.)
        call b%spproj%os_stk%set(1, 'cs',         2.7)
        call b%spproj%os_stk%set(1, 'fraca',      0.1)
        allocate(rmat(p%box,p%box,1))
        do j = 1, p%box
            do i = 1, p%box
                rmat(i,j,1) = sin(0.37 * real(i)) + cos(0.23 * real(j)) + 6. * exp(-real((i-24)**2 + (j-22)**2) / 10.)
            enddo
        enddo
        call raw%new([p%box,p%box,1], p%smpd)
        call raw%set_rmat(rmat, .false.)
        call work%new([p%box,p%box,1], p%smpd)
        call out%new([p%box_crop,p%box_crop,1], p%smpd_crop)
        call out%memoize_mask_coords
        call memoize_ft_maps(out%get_ldim(), out%get_smpd())
        call out_pd%new([p%box_croppd,p%box_croppd,1], p%smpd_crop)
        call rec%new(  [p%box_crop,p%box_crop,1], p%smpd_crop)
        call obs%new(  [p%box_crop,p%box_crop,1], p%smpd_crop)
        call obs_l%new([p%box_crop,p%box_crop,1], p%smpd_crop)
        ! on the disk (not yet centred)
        call b%spproj_field%set(1, 'shsig', -1.)
        call record_and_reread
        call assert_true(b%obs_on_box(1), 'the disk particle''s preparation notes the box''s mask')
        call work%copy(raw)
        call prep_rec_observation(work, b%lmsk, obs_l, .false.)
        c      = obs_l%get_rmat()
        d_lmsk = maxval(abs(a - c)) / scale
        write(*,'(A,ES10.2,A,ES10.2)') '  disk: |record - reread| ', d_box, ', |record - ordinary-mask reread| ', d_lmsk
        call assert_true(d_box <= 1.e-5, 'the reread equals the record under the noted mask')
        call assert_true(d_lmsk > 1.e-2, 'the ordinary mask would give another observation')
        ! in its window
        call b%spproj_field%set(1, 'shsig', 0.1)
        call record_and_reread
        call assert_false(b%obs_on_box(1), 'the window particle''s preparation notes the ordinary mask')
        call assert_true(d_box <= 1.e-5, 'its reread equals its record too')
        call raw%kill
        call work%kill
        call out%kill
        call out_pd%kill
        call rec%kill
        call obs%kill
        call obs_l%kill
        call srch%kill
        call clean_strategy3D
        call b%pftc%kill
        call b%kill_strategy3D_tbox
        call b%kill_general_tbox
        call cline%kill
        call del_file(PHANTOM)

    contains

        ! the record writer's transform (the search preparation, then the unshifted crop) against the reread
        subroutine record_and_reread
            call work%copy(raw)
            call prepimg4align(p, b, 1, work, out, out_pd)
            call work%clip(rec)
            call rec%ifft
            call work%copy(raw)
            call prep_rec_observation_ptcl(b, 1, work, obs, .false.)
            a     = rec%get_rmat()
            c     = obs%get_rmat()
            scale = maxval(abs(a))
            d_box = maxval(abs(a - c)) / scale
        end subroutine record_and_reread

    end subroutine test_rec_observation_mask

end module simple_strategy3D_inplane_tester
