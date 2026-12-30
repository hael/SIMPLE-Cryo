!@descr: library-tier end-to-end tests of the flex_pca application on a deterministic two-state phantom
! The fixture exercises the production shared-memory commander path, and once more with a covariance box
! below the native one and a plane cache (the delivered maps stay at the native box).
! It uses a project-backed simulation because publication is part of the application contract: state maps,
! state weights and hard labels must agree. Truth-quality metrics are printed for phase-0 calibration;
! state-count, chance-separation, same-frame map ordering and weight-set consistency are independent guards.
submodule (simple_flex_pca_application) simple_flex_pca_application_tester
use, intrinsic :: ieee_arithmetic,    only: ieee_is_finite
use, intrinsic :: iso_fortran_env,    only: int64, real32
use simple_defs,                      only: CWD_GLOB, STDLEN
use simple_syslib,                    only: file_exists, simple_chdir, simple_mkdir
!$ use omp_lib,                       only: omp_get_max_active_levels, omp_set_max_active_levels
use simple_commanders_flex_pca,       only: commander_flex_pca, apply_flex_pca_defaults
use simple_flex_pca_project_gateway,  only: ensure_canonical_sigma_state
use simple_flex_pca_rounds,           only: flex_pca_rounds_shmem
use simple_test_flex_device_fixture,  only: fixture_pass, fit_calls, test_stage_admission
use simple_fileio,                    only: files_identical
use simple_oris,                      only: oris
use simple_sp_project,                only: sp_project
use simple_test_truth_metrics,        only: compare_to_truth
use simple_test_flex_phantom_fixture, only: create_flex_pca_phantom_fixture, build_flex_pca_phantom_project,&
    &read_state_weight_table, configure_flex_pca_phantom, FLEX_PHANTOM_BOX, FLEX_PHANTOM_NPTCLS, FLEX_PHANTOM_SMPD,&
    &FLEX_PHANTOM_MSKDIAM, FLEX_PHANTOM_LABEL_ACCURACY_MIN
use simple_test_utils,                only: assert_int, assert_true, assert_false, enter_fixture, leave_fixture, set_fixed_seed, tests_failed
use simple_ui,                        only: make_ui
implicit none
#include "simple_local_flags.inc"

integer, parameter :: BOX                = FLEX_PHANTOM_BOX
integer, parameter :: DEFAULT_NPTCLS     = FLEX_PHANTOM_NPTCLS
real,    parameter :: SMPD               = FLEX_PHANTOM_SMPD
real,    parameter :: MSKDIAM            = FLEX_PHANTOM_MSKDIAM
real,    parameter :: LABEL_ACCURACY_MIN = FLEX_PHANTOM_LABEL_ACCURACY_MIN
integer, parameter :: NARMS              = 2
integer, parameter :: NTHR               = 4
integer, parameter :: SEED_APP           = 202610063
real,    parameter :: MAP_CORR_LP        = 8.0

character(len=18), parameter :: ARM_TAG(NARMS)      = [character(len=18) :: 'basis', 'crop48']
! covariance box of each arm (box_crop)
integer,           parameter :: ARM_BOX_CROP(NARMS) = [BOX, 48]

type :: arm_result
    integer :: nstates        = 0
    real    :: label_accuracy = 0.0
    real    :: pc_corr        = 0.0
    real    :: map_corr       = 0.0
    real    :: seconds        = 0.0
end type arm_result

contains

    module subroutine run_flex_estep_phantom( checked )
        class(flex_gpu_pass), allocatable, intent(inout) :: checked
        call run_phantom(checked)
    end subroutine run_flex_estep_phantom

    module subroutine run_all_flex_device_tests()
        call run_phantom()
    end subroutine run_all_flex_device_tests

    subroutine run_phantom( checked )
        class(flex_gpu_pass), allocatable, optional, intent(inout) :: checked
        integer,           parameter :: PARTICLES = 200
        character(len=40), parameter :: PRODUCTS(*) = [character(len=40) :: &
            &'flex_pca_probe.txt', 'flex_pca_probe_fitB.txt', 'flex_pca_probe_merged.txt', 'flex_pca_probe_fullset.txt', &
            &'flex_pca_eigenvalues.txt', 'flex_pca_eigenvalues_fitB.txt', 'flex_pca_eigenvalues_merged.txt', &
            &'flex_pca_merged_pc001.mrc', 'flex_pca_merged_pc002.mrc', 'flex_pca_fullset_pc001.mrc', &
            &'flex_pca_fullset_pc002.mrc', 'flex_pca_embedding.bin', 'flex_pca_coordinates.txt']
        type(string) :: saved, root, truth_a, truth_b, truth_mean, truth_diff, oritab, stack, arm_dir
        type(fit_calls), target :: calls(3), unheld
        integer :: before, arm, i
        write(*,'(a)') '**** running FLEX device stand-ins ****'
        before = tests_failed
        call enter_fixture('flex_devices', saved, root)
        CWD_GLOB = root%to_char()
        call make_ui
        call create_flex_pca_phantom_fixture(root, 1, truth_a, truth_b, truth_mean, truth_diff, oritab, stack, nptcls=PARTICLES)
        if( present(checked) )then
            call build_flex_pca_phantom_project(root//'/phantom.simple', stack, oritab, nptcls=PARTICLES)
            call run_device_arm(truth_mean,1,calls(1),checked)
            call leave_fixture(saved,root,before)
            CWD_GLOB = saved%to_char()
            return
        endif
        call test_stage_admission
        call test_plane_store
        ! Compare the shared PCG and E-step with identical scatter inputs. Ordered
        ! gather has its own double scatter oracle and batch/team byte checks.
        do arm = 1, 3
            arm_dir = root//trim(merge('/tiles ',merge('/host  ','/device',arm==1),arm==3))
            call simple_mkdir(arm_dir)
            call build_flex_pca_phantom_project(arm_dir//'/phantom.simple', stack, oritab, nptcls=PARTICLES)
            call simple_chdir(arm_dir)
            CWD_GLOB = arm_dir%to_char()
            call run_device_arm(truth_mean, arm, calls(arm))
            call simple_chdir(root)
            CWD_GLOB = root%to_char()
        end do
        call assert_int(3, calls(3)%projections, 'one shared projection batch per paired and joint iteration')
        call assert_int(3, calls(3)%batches(1), 'first insertion slot reused by the joint fit')
        call assert_int(2, calls(3)%batches(2), 'second insertion slot used by the paired fits')
        call assert_true(all(calls(3)%folds == [3,2]), 'one packed fetch per fit per iteration')
        call assert_int(11, calls(3)%solves, 'eight paired solves plus merge and two joint solves')
        call assert_int(4, calls(3)%releases, 'each borrowed device released once')
        call assert_int(11, calls(2)%solves, 'shared solver exercised with the host scatter')
        call assert_int(3, calls(2)%projections, 'shared projection exercised with the host scatter')
        ! the planes held across the passes give the bytes of planes prepared in every pass
        arm_dir = root//'/fresh'
        call simple_mkdir(arm_dir)
        call build_flex_pca_phantom_project(arm_dir//'/phantom.simple', stack, oritab, nptcls=PARTICLES)
        call simple_chdir(arm_dir)
        CWD_GLOB = arm_dir%to_char()
        call run_device_arm(truth_mean, 1, unheld, planes_room=0_int64)
        call simple_chdir(root)
        CWD_GLOB = root%to_char()
        do i = 1, size(PRODUCTS)
            call assert_true(files_identical(root//'/host/'//trim(PRODUCTS(i)),root//'/fresh/'//trim(PRODUCTS(i))), &
                &'held planes reproduce the bytes of fresh ones for '//trim(PRODUCTS(i)))
        end do
        do i = 1, size(PRODUCTS)
            call assert_true(files_identical(root//'/host/'//trim(PRODUCTS(i)),root//'/device/'//trim(PRODUCTS(i))), &
                &'device stand-ins reproduce host bytes for '//trim(PRODUCTS(i)))
        end do
        call leave_fixture(saved, root, before)
        CWD_GLOB = saved%to_char()
    end subroutine run_phantom

    subroutine run_device_arm( mean, arm, calls, checked, planes_room )
        class(flex_gpu_pass), allocatable, optional, intent(inout) :: checked
        class(string),                               intent(in)    :: mean
        integer,                                     intent(in)    :: arm
        type(fit_calls),      target,                intent(inout) :: calls
        integer(int64),       optional,              intent(in)    :: planes_room
        class(cmdline),    allocatable :: cline
        class(parameters), allocatable :: params
        class(builder),    allocatable :: build
        type(flex_pca_rounds_shmem) :: rounds
        type(flex_pca_application)  :: app
        allocate(cline,params,build)
        call configure_flex_pca_phantom(cline, mean, 1, 1, box_crop=28)
        call cline%set('lp', 12.0)
        ! The paired merge requires the two successive basis frames.
        call cline%set('maxits_rec', 1)
        call cline%set('rec_states', 'no')
        call set_fixed_seed(SEED_APP, propagate=.true.)
        call apply_flex_pca_defaults(cline)
        call build%init_params_and_build_general_tbox(cline, params, do3d=.true.)
        call ensure_canonical_sigma_state(params, build, cline)
        rounds%fit_sel = params%pcafit
        if( present(checked) )then
            call move_alloc(checked,app%gpu)
        else if( arm > 1 )then
            allocate(fixture_pass :: app%gpu)
            select type(pass => app%gpu)
                type is(fixture_pass)
                    pass%calls => calls
                    pass%tiles = arm == 3
            end select
        endif
        if( present(planes_room) ) app%planes_room = planes_room
        call app%run(params, build, cline, rounds)
        call build%kill_general_tbox
        call cline%kill
    end subroutine run_device_arm

    module subroutine run_all_flex_pca_application_tests()
        type(string) :: cwd_saved, root
        integer      :: nfail0
        write(*,'(A)') '**** running flex_pca application phantom ****'
        nfail0 = tests_failed
        call enter_fixture('flex_pca_two_state', cwd_saved, root)
        CWD_GLOB = root%to_char()
        call make_ui
        call test_two_state_arms(root)
        call leave_fixture(cwd_saved, root, nfail0)
        CWD_GLOB = cwd_saved%to_char()
    end subroutine run_all_flex_pca_application_tests

    ! The same simulated particles and truth are used in every arm, so a setting cannot hide behind a changed
    ! random draw. The application itself is re-seeded per arm.
    subroutine test_two_state_arms( root )
        class(string), intent(in) :: root
        type(arm_result) :: result(NARMS)
        type(string)     :: truth_a, truth_b, truth_mean, truth_diff, oritab, stack, arm_dir
        integer          :: arm
        call create_flex_pca_phantom_fixture(root, NTHR, truth_a, truth_b, truth_mean, truth_diff, oritab, stack)
        do arm = 1, NARMS
            arm_dir = root//'/'//trim(ARM_TAG(arm))
            call simple_mkdir(arm_dir)
            call build_flex_pca_phantom_project(arm_dir//'/phantom.simple', stack, oritab)
            call simple_chdir(arm_dir)
            CWD_GLOB = arm_dir%to_char()
            call run_application_arm(ARM_BOX_CROP(arm), truth_mean, result(arm))
            call validate_arm(ARM_TAG(arm), truth_a, truth_b, truth_diff, result(arm))
            call simple_chdir(root)
            CWD_GLOB = root%to_char()
        enddo
        write(logfhandle,'(A)') '>>> FLEX_PCA TWO-STATE PHANTOM PHASE-0 OBSERVATIONS'
        do arm = 1, NARMS
            write(logfhandle,'(A,A,A,I0,A,F7.4,A,F7.4,A,F7.4,A,F9.1)') '>>>   ', trim(ARM_TAG(arm)), &
                &' states=', result(arm)%nstates, ' label_accuracy=', result(arm)%label_accuracy, &
                &' pc_corr=', result(arm)%pc_corr, ' min_matched_corr=', result(arm)%map_corr, &
                &' commander_seconds=', result(arm)%seconds
        enddo
    end subroutine test_two_state_arms

    subroutine run_application_arm( box_crop, truth_mean, result )
        integer,          intent(in)  :: box_crop
        class(string),    intent(in)  :: truth_mean
        type(arm_result), intent(out) :: result
        class(cmdline),            allocatable :: cline
        class(commander_flex_pca), allocatable :: flex_pca
        integer(timer_int_kind) :: started
        integer                 :: levels_saved
        allocate(cline, flex_pca)
        result = arm_result()
        call configure_flex_pca_phantom(cline, truth_mean, 1, NTHR, box_crop=box_crop)
        if( box_crop < BOX ) call cline%set('cache_dir', trim(CWD_GLOB))
        call set_fixed_seed(SEED_APP, propagate=.true.)
        ! the run leaves the process's OpenMP nesting level as it found it
        !$ levels_saved = omp_get_max_active_levels()
        !$ call omp_set_max_active_levels(2)
        started = tic()
        call flex_pca%execute(cline)
        result%seconds = real(toc(started))
        if( L_BENCH_GLOB )then
            ! Two paired iterations and a joint pass. Each pair shares the pass and owns two systems.
            call check_records('FLEX_PCA', 1, 'paired iterations : ', 1)
            call check_records('FLEX_FIT', 3, 'stage : paired', 2)
            call check_records('FLEX_MSTEP', 6, 'Gram accumulation : ', 5)
            call check_prepared('FLEX_FIT', DEFAULT_NPTCLS)
        endif
        !$ call assert_int(2, omp_get_max_active_levels(), 'flex_pca leaves the OpenMP nesting level as found')
        !$ call omp_set_max_active_levels(levels_saved)
        call cline%kill
        deallocate(flex_pca, cline)
    end subroutine run_application_arm

    ! Check the report structure and multiplicity, independently of the machine's speed.
    ! every record of family counts each particle prepared once, however many passes read it
    subroutine check_prepared( family, expected )
        use simple_bench_io, only: bench_report_fname
        character(len=*), intent(in) :: family
        integer,          intent(in) :: expected
        character(len=*), parameter :: KEY = 'prepared (cumulative particles) : '
        type(string)          :: fname
        character(len=STDLEN) :: line
        integer               :: u, ios, hits, n
        fname = bench_report_fname(family)
        open(newunit=u, file=fname%to_char(), action='read', status='old', iostat=ios)
        call assert_int(0, ios, family//' report opens for its prepared particles')
        if( ios /= 0 ) return
        hits = 0
        do
            read(u,'(a)',iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line,KEY) /= 1 ) cycle
            read(line(len(KEY)+1:),*) n
            call assert_int(expected, n, family//' particles prepared once in the run')
            hits = hits + 1
        end do
        close(u)
        call assert_true(hits > 0, family//' records its prepared particles')
    end subroutine check_prepared

    ! A batch comes back as it was inside the window its band needs and zero beyond it; a part's file fills its rows of
    ! a store of the whole selection; files of other planes or cut short, and a room one byte short, hold nothing
    subroutine test_plane_store
        use simple_type_defs,       only: fplane_type
        use simple_fileio,          only: file_exists
        use simple_flex_pca_planes, only: plane_window_bytes
        integer,        parameter :: NROWS = 9, N = 6, NBAND = 5, EDGE = NBAND+1, NYQ = 12
        integer,        parameter :: PINDS(N) = [2,3,5,6,8,9]
        integer,        parameter :: AREA     = (2*EDGE+1)*(EDGE+1)
        integer(int64), parameter :: KEY      = 77_int64
        type(flex_plane_store) :: part, whole
        type(fplane_type)      :: made(N), got(N)
        type(string)           :: fname, short
        character(len=1), allocatable :: bytes(:)
        integer(int64) :: need
        integer        :: i, u, nbytes
        logical        :: ok
        do i = 1, N
            call make_plane(made(i))
        end do
        need  = plane_window_bytes(AREA, 3)
        fname = 'planes_test_part1.bin'
        short = 'planes_test_short.bin'
        call part%enable(NROWS, PINDS(:3), KEY, need-1_int64)
        call part%store(PINDS(:3), made(:3))
        call part%fetch(PINDS(:3), got(:3), .false., ok)
        call assert_false(ok, 'a plane store with a room one byte short holds nothing')
        call assert_int(0, part%window_area(), 'and reports no held samples')
        call part%kill
        call part%enable(NROWS, PINDS(:3), KEY, need)
        call part%fetch(PINDS(:3), got(:3), .false., ok)
        call assert_false(ok, 'an empty plane store serves nothing')
        call part%store(PINDS(:2), made(:2))
        call assert_false(part%is_complete(), 'two of three planes are no complete store')
        call part%fetch(PINDS(2:3), got(2:3), .false., ok)
        call assert_false(ok, 'a batch with one plane missing is not served')
        call part%store(PINDS(3:3), made(3:3))
        call assert_true(part%is_complete(), 'three of three planes')
        call assert_int(AREA, part%window_area(), 'the samples of a held plane')
        call part%fetch(PINDS(:3), got(:3), .false., ok)
        call assert_true(ok, 'a held batch is served')
        do i = 1, 3
            call assert_true(same_window(made(i), got(i)), 'a held plane is the prepared one in its window')
        end do
        call part%write_part(fname)
        call whole%enable(NROWS, PINDS, KEY+1_int64, 100_int64*need)
        call whole%read_part(fname, ok)
        call assert_false(ok, 'planes of another preparation are refused')
        call whole%kill
        call whole%enable(NROWS, PINDS, KEY, 100_int64*need)
        inquire(file=fname%to_char(), size=nbytes)
        allocate(bytes(nbytes-4))
        open(newunit=u, file=fname%to_char(), access='stream', action='read', status='old')
        read(u) bytes
        close(u)
        open(newunit=u, file=short%to_char(), access='stream', action='write', status='replace')
        write(u) bytes
        close(u)
        call whole%read_part(short, ok)
        call assert_false(ok, 'a part file cut short is refused')
        call whole%fetch(PINDS(:3), got(:3), .false., ok)
        call assert_false(ok, 'and none of its planes are served')
        call whole%read_part(string('planes_test_missing.bin'), ok)
        call assert_false(ok, 'a part file that is not there is refused')
        call whole%read_part(fname, ok)
        call assert_true(ok, 'a part''s planes enter the store of the selection')
        do i = 1, 3
            call make_plane(got(i))
        end do
        call whole%fetch(PINDS(:3), got(:3), .false., ok)
        call assert_true(ok, 'and are served from it')
        do i = 1, 3
            call assert_true(same_window(made(i), got(i)), 'a plane read back is the prepared one in its window')
        end do
        call whole%fetch(PINDS(3:4), got(3:4), .false., ok)
        call assert_false(ok, 'the other parts'' planes are still missing')
        call whole%store(PINDS(4:), made(4:))
        call assert_true(whole%is_complete(), 'the store of the selection is complete')
        call part%kill
        call whole%kill
        call del_file(fname)
        call del_file(short)
        call assert_false(file_exists(fname), 'no part file is left')
      contains
        subroutine make_plane( fpl )
            type(fplane_type), intent(inout) :: fpl
            real :: r(5,-NYQ:NYQ,-NYQ:0)
            call random_number(r)
            fpl%frlims(1,:) = [-2*NYQ,2*NYQ]
            fpl%frlims(2,:) = [-2*NYQ,2*NYQ]
            fpl%shconst     = [0.1,0.2,0.]
            fpl%nyq         = 2*NBAND
            if( allocated(fpl%cmplx_plane) ) deallocate(fpl%cmplx_plane, fpl%transfer_plane, fpl%ctfsq_plane)
            allocate(fpl%cmplx_plane(-NYQ:NYQ,-NYQ:0), fpl%transfer_plane(-NYQ:NYQ,-NYQ:0), fpl%ctfsq_plane(-NYQ:NYQ,-NYQ:0))
            fpl%cmplx_plane    = cmplx(r(1,:,:)+0.1, r(2,:,:)+0.1)
            fpl%transfer_plane = cmplx(r(3,:,:)+0.1, r(4,:,:)+0.1)
            fpl%ctfsq_plane    = r(5,:,:)+0.1
        end subroutine make_plane

        logical function same_window( a, b )
            type(fplane_type), intent(in) :: a, b
            integer :: h, k
            same_window = b%nyq == a%nyq .and. all(b%frlims == a%frlims) .and. all(b%shconst == a%shconst) .and. &
                &all(lbound(b%cmplx_plane) == lbound(a%cmplx_plane)) .and. all(ubound(b%cmplx_plane) == ubound(a%cmplx_plane))
            if( .not. same_window ) return
            do k = -NYQ, 0
                do h = -NYQ, NYQ
                    if( abs(h) <= EDGE .and. abs(k) <= EDGE )then
                        same_window = same_window .and. b%cmplx_plane(h,k) == a%cmplx_plane(h,k) .and. &
                            &b%transfer_plane(h,k) == a%transfer_plane(h,k) .and. b%ctfsq_plane(h,k) == a%ctfsq_plane(h,k)
                    else
                        same_window = same_window .and. b%cmplx_plane(h,k) == (0.,0.) .and. &
                            &b%transfer_plane(h,k) == (0.,0.) .and. b%ctfsq_plane(h,k) == 0.
                    endif
                end do
            end do
        end function same_window
    end subroutine test_plane_store

    subroutine check_records( family, expected, key, matches )
        use simple_bench_io, only: bench_report_fname
        character(len=*), intent(in) :: family, key
        integer,          intent(in) :: expected, matches
        type(string)          :: fname
        character(len=STDLEN) :: line
        integer               :: u, ios, records, hits, totals
        logical               :: timing
        fname = bench_report_fname(family)
        open(newunit=u, file=fname%to_char(), action='read', status='old', iostat=ios)
        call assert_int(0, ios, family//' report opens')
        if( ios /= 0 ) return
        records = 0
        totals = 0
        hits = 0
        timing = .false.
        do
            read(u,'(a)',iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line,'***') == 1 ) timing = line == '*** TIMINGS (s) ***'
            if( line == '*** BENCHMARK RECORD ***' ) records = records + 1
            if( timing .and. index(line,'total wall : ') == 1 ) totals = totals + 1
            if( index(line,key) == 1 .and. (timing .or. index(key,'stage') == 1) ) hits = hits + 1
        end do
        close(u)
        call assert_int(expected, records, family//' complete record count')
        call assert_int(expected, totals, family//' one wall total per record')
        call assert_int(matches, hits, family//' occurrences of '//key)
    end subroutine check_records

    subroutine validate_arm( tag, truth_a, truth_b, truth_diff, result )
        character(len=*), intent(in)    :: tag
        class(string),    intent(in)    :: truth_a, truth_b, truth_diff
        type(arm_result), intent(inout) :: result
        class(sp_project), allocatable :: project
        class(oris),       allocatable :: field
        real(real32),      allocatable :: weights(:,:)
        integer,           allocatable :: labels(:)
        integer,           allocatable :: truth_counts(:,:)
        real,              allocatable :: corr(:,:)
        integer               :: status, i, state, state_a, state_b, matched_a, matched_b, truth_label, predicted
        integer               :: nlabel_mismatch, nweight_mismatch, nselection_mismatch
        character(len=STDLEN) :: message
        character(len=STDLEN) :: state_tag
        real                  :: best_score
        allocate(project, field)
        call project%read(string('phantom.simple'))
        field = project%os_ptcl3D
        call read_state_weight_table(project, field, result%nstates, weights, labels, status, message)
        call assert_int(0, status, trim(tag)//': delivered flex-weight set validates')
        if( status /= 0 )then
            write(logfhandle,'(A,A)') '>>> FLEX_PCA PHANTOM weight-store failure: ', trim(message)
            call field%kill
            call project%kill
            deallocate(field, project)
            if( allocated(weights) ) deallocate(weights)
            if( allocated(labels)  ) deallocate(labels)
            return
        endif
        call assert_true(result%nstates >= 2, trim(tag)//': publication retains representatives of both truth modes')
        call assert_true(result%nstates <= 3, trim(tag)//': automatic merge respects the requested state ceiling')
        allocate(truth_counts(result%nstates,2), source=0)
        nlabel_mismatch = 0
        nweight_mismatch = 0
        nselection_mismatch = 0
        do i = 1, DEFAULT_NPTCLS
            if( (sum(weights(:,i)) > 0.) .neqv. (project%os_ptcl3D%get_state(i) > 0) ) &
                &nselection_mismatch = nselection_mismatch + 1
            truth_label = merge(1, 2, mod(i,2) == 1)
            if( labels(i) >= 1 .and. labels(i) <= result%nstates ) &
                &truth_counts(labels(i),truth_label) = truth_counts(labels(i),truth_label) + 1
            if( int(labels(i)) /= project%os_ptcl3D%get_state(i) ) nlabel_mismatch = nlabel_mismatch + 1
            if( labels(i) > 0 )then
                predicted = maxloc(weights(:,i), dim=1)
                if( int(labels(i)) /= predicted ) nweight_mismatch = nweight_mismatch + 1
            endif
        enddo
        result%label_accuracy = real(sum(maxval(truth_counts,dim=2))) / real(DEFAULT_NPTCLS)
        call assert_true(result%label_accuracy >= LABEL_ACCURACY_MIN, &
            &trim(tag)//': published state labels separate the two truth modes from chance')
        call assert_int(0, nlabel_mismatch, trim(tag)//': weight flags and project labels agree')
        call assert_int(0, nweight_mismatch, trim(tag)//': hard labels select the maximum kernel weight')
        call assert_int(0, nselection_mismatch, trim(tag)//': the weight set selects exactly the particles with state > 0')
        result%pc_corr = leading_pc_correlation(tag, truth_diff)
        call assert_true(ieee_is_finite(result%pc_corr), trim(tag)//': leading eigenvolume correlation is finite')
        allocate(corr(result%nstates,2))
        do state = 1, result%nstates
            write(state_tag,'(A,"_s",I0)') trim(tag), state
            call state_truth_correlations(project, state, truth_a, truth_b, trim(state_tag), corr(state,:))
        enddo
        best_score = -huge(best_score)
        matched_a = 0
        matched_b = 0
        do state_a = 1, result%nstates
            do state_b = 1, result%nstates
                if( state_a == state_b ) cycle
                if( corr(state_a,1) + corr(state_b,2) > best_score )then
                    best_score = corr(state_a,1) + corr(state_b,2)
                    matched_a = state_a
                    matched_b = state_b
                endif
            enddo
        enddo
        if( matched_a > 0 .and. matched_b > 0 )then
            result%map_corr = min(corr(matched_a,1), corr(matched_b,2))
            call assert_true(corr(matched_a,1) > corr(matched_a,2), &
                &trim(tag)//': matched mode-A map prefers truth A over truth B')
            call assert_true(corr(matched_b,2) > corr(matched_b,1), &
                &trim(tag)//': matched mode-B map prefers truth B over truth A')
        else
            result%map_corr = 0.0
            call assert_true(.false., trim(tag)//': two distinct delivered maps can be matched to truth')
        endif
        write(logfhandle,'(A,A,A)') '>>> FLEX_PCA PHANTOM ', trim(tag), &
            &' state truth counts/correlations: state nA nB corrA corrB'
        do state = 1, result%nstates
            write(logfhandle,'(A,I0,2(1X,I0),2(1X,F9.6))') '>>>   ', state, truth_counts(state,:), corr(state,:)
        enddo
        write(logfhandle,'(A,I0,A,I0,A,F9.6)') '>>>   matched truth states: A=', matched_a, &
            &' B=', matched_b, ' min_own_corr=', result%map_corr
        call field%kill
        call project%kill
        deallocate(field, project)
        call ab_dump(tag, weights, labels)
        deallocate(weights, labels, truth_counts, corr)
    end subroutine validate_arm

    ! With SIMPLE_FLEX_AB_DIR set, the arm's embedding file and its published weights and hard labels
    ! are kept there as <tag>_embedding.bin and <tag>_weights.txt (row: label, then one weight per
    ! state), so two trees can be compared
    subroutine ab_dump( tag, weights, labels )
        use simple_fileio, only: simple_copy_file
        character(len=*), intent(in) :: tag
        real(real32),     intent(in) :: weights(:,:) ! (nstates, nptcls)
        integer,          intent(in) :: labels(:)
        character(len=4096) :: dir
        integer             :: dirlen, status, u, i
        call get_environment_variable('SIMPLE_FLEX_AB_DIR', dir, dirlen, status)
        if( status /= 0 .or. dirlen == 0 ) return
        call simple_copy_file(string('flex_pca_embedding.bin'), string(trim(dir)//'/'//trim(tag)//'_embedding.bin'))
        open(newunit=u, file=trim(dir)//'/'//trim(tag)//'_weights.txt', status='replace', action='write')
        do i = 1, size(labels)
            write(u,'(I0,*(1X,ES16.9))') labels(i), weights(:,i)
        enddo
        close(u)
    end subroutine ab_dump

    ! on the eigenvolume's box (the covariance box, box_crop), the truth Fourier-cropped to it
    real function leading_pc_correlation( tag, truth_diff ) result( corr )
        use simple_imghead, only: find_ldim_nptcls
        character(len=*), intent(in) :: tag
        class(string),    intent(in) :: truth_diff
        type(image)  :: truth, pc
        type(string) :: pcfile
        real         :: smpd_pc
        integer      :: ldim_pc(3), ifoo
        corr = 0.0
        pcfile = 'flex_pca_fullset_pc001.mrc'
        call assert_true(file_exists(pcfile), trim(tag)//': full-set leading eigenvolume is delivered')
        if( .not. file_exists(pcfile) ) return
        call find_ldim_nptcls(pcfile, ldim_pc, ifoo)
        smpd_pc = SMPD * real(BOX) / real(ldim_pc(1))
        call truth%read_and_crop(truth_diff, SMPD, ldim_pc(1), smpd_pc)
        call pc%new(ldim_pc, smpd_pc, wthreads=.false.)
        call pc%read(pcfile)
        corr = abs(truth%real_corr(pc))
        call truth%kill
        call pc%kill
    end function leading_pc_correlation

    subroutine state_truth_correlations( project, state, truth_a, truth_b, tag, corr )
        class(sp_project), intent(in)  :: project
        integer,           intent(in)  :: state
        class(string),     intent(in)  :: truth_a, truth_b
        character(len=*),  intent(in)  :: tag
        real,              intent(out) :: corr(2)
        type(string) :: map
        real         :: smpd, fsc05, fsc0143
        integer      :: box
        call project%get_vol('vol', state, map, smpd, box)
        call assert_true(file_exists(map), trim(tag)//': delivered state map exists')
        if( .not. file_exists(map) )then
            corr = 0.0
            return
        endif
        call compare_to_truth(truth_a, map, MSKDIAM, corr(1), fsc05, fsc0143, corr_lp=MAP_CORR_LP)
        call compare_to_truth(truth_b, map, MSKDIAM, corr(2), fsc05, fsc0143, corr_lp=MAP_CORR_LP)
        call map%kill
    end subroutine state_truth_correlations

end submodule simple_flex_pca_application_tester
