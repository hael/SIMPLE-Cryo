!@descr: library tests of the in-process stream stages: optics assignment, picking references, pick and extract
! Each test builds its fixture in a fresh directory under the suite's working directory, runs the
! production stage or commander with the arguments the stream gives it, and removes the directory
! only if every check passed (otherwise it is kept and logged). The preprocessing stage submits
! worker jobs, so it stays a workflow test (stream_preproc).
module simple_stream_tester
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use simple_core_module_api
use simple_test_image_fixture, only: draw_square
use simple_test_pick_fixture,  only: make_asymmetric_reference, plant_copies, plant_discs, plant_carbon, count_matches
use simple_cmdline,            only: cmdline
use simple_sp_project,         only: sp_project
use simple_image,              only: image
use simple_test_utils,         only: assert_int, assert_real, assert_true, enter_fixture, leave_fixture, set_fixed_seed,&
    &tests_failed
implicit none
private
public :: run_all_stream_optics_tests, run_all_stream_pickrefs_tests, run_all_stream_pick_extract_tests

contains

    subroutine run_all_stream_optics_tests()
        write(*,'(A)') '**** running all stream optics assignment tests ****'
        call test_assign_optics_two_shift_clusters()
    end subroutine run_all_stream_optics_tests

    subroutine run_all_stream_pickrefs_tests()
        write(*,'(A)') '**** running all stream picking reference tests ****'
        call test_make_pickrefs_expansion()
    end subroutine run_all_stream_pickrefs_tests

    subroutine run_all_stream_pick_extract_tests()
        write(*,'(A)') '**** running all stream pick and extract tests ****'
        call test_extraction_refusals()
        call test_pick_extract_three_particles()
        call test_refpick_planted_copies()
        call test_pick_extract_region_of_interest()
        call test_segdiam_pick_planted_discs()
        call test_first_picks_handed_on()
        call test_mini_stream_selection()
    end subroutine run_all_stream_pick_extract_tests

    ! the optics-assignment stage (commander_stream_p02_assign_optics) on a completed preprocessing batch
    ! of five micrographs whose beam-image shifts form two clusters, near (0,0) twice and near
    ! (5,5) three times: two optics groups with those populations and centroids, every
    ! micrograph in its cluster's group, and the STAR files and the optics map written. The
    ! stage imports a project only once it is LONGTIME (60 s) old, so this takes a minute.
    subroutine test_assign_optics_two_shift_clusters()
        use simple_commanders_stream_p02_assign_optics, only: commander_stream_p02_assign_optics
        character(len=*),  parameter   :: TEST_PROJFILE                = 'test_assign_optics.simple'
        character(len=*),  parameter   :: TEST_OUTDIR                  = 'stream_assign_optics'
        real,              parameter   :: SMPD                         = 1.3
        real,              parameter   :: CS                           = 2.7
        real,              parameter   :: KV                           = 300.0
        real,              parameter   :: FRACA                        = 0.1
        real,              parameter   :: SHIFT_X(STREAM_NMOVS_SET)    = [0.0, 0.1, 5.0, 5.1, 4.9]
        real,              parameter   :: SHIFT_Y(STREAM_NMOVS_SET)    = [0.0,-0.1, 5.0, 4.9, 5.1]
        integer,           parameter   :: TILT_GROUP(STREAM_NMOVS_SET) = [1, 1, 2, 2, 2]
        class(cmdline),    allocatable :: cline_assign
        class(sp_project), allocatable :: upstream, result
        type(commander_stream_p02_assign_optics) :: xassign_optics
        type(string)                             :: cwd_saved, fixture_root, preproc_root, completed_dir
        type(string)                             :: batch_path, project_path, output_dir, fname
        integer                                  :: i, nfail0, group_a, group_b
        logical                                  :: l_groups
        allocate(cline_assign, upstream, result)
        write(*,'(A)') 'test_assign_optics_two_shift_clusters'
        nfail0 = tests_failed
        call enter_fixture('test_assign_optics', cwd_saved, fixture_root)
        ! the directories and the completed five-micrograph project that preprocessing emits
        preproc_root = filepath(fixture_root, 'preproc')
        call simple_mkdir(preproc_root)
        call simple_mkdir(filepath(preproc_root, 'spprojs'))
        completed_dir = filepath(preproc_root, 'spprojs_completed')
        call simple_mkdir(completed_dir)
        batch_path = filepath(completed_dir, '00001.simple')
        call upstream%os_mic%new(STREAM_NMOVS_SET, is_ptcl=.false.)
        do i = 1, STREAM_NMOVS_SET
            fname = 'synthetic_'//int2str_pad(i, 3)
            call upstream%os_mic%set(i, 'movie',       filepath(preproc_root, fname//'.mrc'))
            call upstream%os_mic%set(i, 'intg',        filepath(preproc_root, fname//'_intg.mrc'))
            call upstream%os_mic%set(i, 'mc_starfile', filepath(preproc_root, fname//'.star'))
            call upstream%os_mic%set(i, 'ctfjpg',      filepath(preproc_root, fname//'_ctf.jpg'))
            call upstream%os_mic%set(i, 'boxfile',     filepath(preproc_root, fname//'.box'))
            call upstream%os_mic%set(i, 'imgkind',     'mic')
            call upstream%os_mic%set(i, 'state',       1.0)
            call upstream%os_mic%set(i, 'importind',   real(i))
            call upstream%os_mic%set(i, 'xdim',        512.0)
            call upstream%os_mic%set(i, 'ydim',        512.0)
            call upstream%os_mic%set(i, 'nframes',     8.0)
            call upstream%os_mic%set(i, 'smpd',        SMPD)
            call upstream%os_mic%set(i, 'cs',          CS)
            call upstream%os_mic%set(i, 'kv',          KV)
            call upstream%os_mic%set(i, 'fraca',       FRACA)
            call upstream%os_mic%set(i, 'dfx',         1.5 + 0.1 * real(i))
            call upstream%os_mic%set(i, 'dfy',         1.6 + 0.1 * real(i))
            call upstream%os_mic%set(i, 'angast',      10.0 * real(i))
            call upstream%os_mic%set(i, 'phshift',     0.0)
            call upstream%os_mic%set(i, 'ctfres',      4.0)
            call upstream%os_mic%set(i, 'icefrac',     0.1)
            call upstream%os_mic%set(i, 'astig',       0.1)
            call upstream%os_mic%set(i, 'shiftx',      SHIFT_X(i))
            call upstream%os_mic%set(i, 'shifty',      SHIFT_Y(i))
            call upstream%os_mic%set(i, 'tiltgrp',     real(TILT_GROUP(i)))
        enddo
        call upstream%update_projinfo(batch_path)
        call upstream%write(batch_path)
        call upstream%kill
        ! the stage, as the stream master starts it, stopping after the five micrographs
        project_path = filepath(fixture_root, TEST_PROJFILE)
        call cline_assign%set('prg',        'assign_optics')
        call cline_assign%set('projfile',   project_path)
        call cline_assign%set('dir_target', preproc_root)
        call cline_assign%set('outdir',     TEST_OUTDIR)
        call cline_assign%set('nthr',       1)
        call cline_assign%set('nmics',      STREAM_NMOVS_SET)
        call cline_assign%set('beamtilt',   'yes')
        call cline_assign%set('tilt_thres', 0.5)
        call xassign_optics%execute(cline_assign)
        ! the stage works in its own directory
        project_path = cline_assign%get_carg('projfile')
        call simple_getcwd(output_dir)
        call simple_chdir(fixture_root)
        call assert_true(file_exists(project_path), 'the output project exists')
        if( file_exists(project_path) )then
            call result%read(project_path)
            call assert_int(STREAM_NMOVS_SET, result%os_mic%get_noris(),    'the project holds the five micrographs')
            call assert_int(2,                result%os_optics%get_noris(), 'two optics groups')
            if( result%os_mic%get_noris() == STREAM_NMOVS_SET .and. result%os_optics%get_noris() == 2 )then
                group_a  = result%os_mic%get_int(1, 'ogid')
                group_b  = result%os_mic%get_int(3, 'ogid')
                l_groups = group_a /= group_b .and. all([group_a, group_b] >= 1) .and. all([group_a, group_b] <= 2)
                call assert_true(l_groups, 'the two shift clusters are in different optics groups')
                if( l_groups )then
                    call assert_int(group_a, result%os_mic%get_int(2, 'ogid'), 'micrograph 2 is in the (0,0) group')
                    call assert_int(group_b, result%os_mic%get_int(4, 'ogid'), 'micrograph 4 is in the (5,5) group')
                    call assert_int(group_b, result%os_mic%get_int(5, 'ogid'), 'micrograph 5 is in the (5,5) group')
                    call assert_int(2, nint(result%os_optics%get(group_a, 'pop')), 'the (0,0) group holds two micrographs')
                    call assert_int(3, nint(result%os_optics%get(group_b, 'pop')), 'the (5,5) group holds three micrographs')
                    ! the means of the planted shifts; 0.01 is slack, not derived
                    call assert_real( 0.05, result%os_optics%get(group_a, 'opcx'), 0.01, 'the (0,0) group centroid, x')
                    call assert_real(-0.05, result%os_optics%get(group_a, 'opcy'), 0.01, 'the (0,0) group centroid, y')
                    call assert_real( 5.00, result%os_optics%get(group_b, 'opcx'), 0.01, 'the (5,5) group centroid, x')
                    call assert_real( 5.00, result%os_optics%get(group_b, 'opcy'), 0.01, 'the (5,5) group centroid, y')
                endif
            endif
            call result%kill
        endif
        call assert_true(file_exists(filepath(output_dir, 'optics.star')),      'optics.star is written')
        call assert_true(file_exists(filepath(output_dir, 'micrographs.star')), 'micrographs.star is written')
        call assert_true(file_exists(filepath(output_dir, OPTICS_MAP_PREFIX//'1'//TXT_EXT)), &
            &'the optics map table is written')
        call assert_true(file_exists(filepath(output_dir, OPTICS_MAP_PREFIX//'1'//METADATA_EXT)), &
            &'the optics map project is written')
        call cline_assign%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_assign_optics_two_shift_clusters

    ! make_pickrefs, as the stream's reference-generation stage runs it, on three asymmetric
    ! class-average-like images of 64^2: 3 x 4 rotations x 2 mirrors references, square, no larger
    ! than the source box, at the source sampling; the diameter metadata the picking stage reads
    ! (diam_max, mskdiam, box_for_pick = the reference box, box_for_extract >= box_for_pick); the
    ! source preview and the completion marker
    subroutine test_make_pickrefs_expansion()
        use simple_commanders_pick, only: commander_make_pickrefs
        character(len=*), parameter   :: SOURCE_STACK   = 'source_references.mrcs'
        character(len=*), parameter   :: TEST_OUTDIR    = 'stream_gen_pickrefs'
        character(len=*), parameter   :: OUTPUT_STACK   = PICKREFS_FBODY//MRC_EXT
        character(len=*), parameter   :: SOURCE_PREVIEW = 'pickrefs_source.jpeg'
        character(len=*), parameter   :: FINISHED_FILE  = 'MAKE_PICKREFS_FINISHED'
        real,             parameter   :: SMPD           = 2.0
        integer,          parameter   :: SOURCE_BOX     = 64
        integer,          parameter   :: NSOURCE_REFS   = 3
        integer,          parameter   :: NROTS          = 4
        class(cmdline),   allocatable :: cline_make_pickrefs
        type(commander_make_pickrefs) :: xmake_pickrefs
        type(image)                   :: reference, feature
        type(oris)                    :: moldiam_meta
        type(string)                  :: cwd_saved, fixture_root, source_path, output_dir, output_path, moldiam_path
        integer                       :: i, nfail0, ldim(3), nrefs, box_for_pick, box_for_extract
        real                          :: diam_max, mskdiam
        logical                       :: l_fields
        allocate(cline_make_pickrefs)
        write(*,'(A)') 'test_make_pickrefs_expansion'
        nfail0 = tests_failed
        call enter_fixture('test_gen_pickrefs', cwd_saved, fixture_root)
        ! three compact asymmetric images: a centred square and an off-centre feature
        do i = 1, NSOURCE_REFS
            call reference%new([SOURCE_BOX, SOURCE_BOX, 1], SMPD, wthreads=.false.)
            call draw_square(reference, 5 + i)
            call feature%new([SOURCE_BOX, SOURCE_BOX, 1], SMPD, wthreads=.false.)
            call draw_square(feature, 2 + i)
            call feature%shift([real(7 + 2 * i), real(-5 + i), 0.])
            call reference%add(feature)
            call reference%write(string(SOURCE_STACK), i, del_if_exists=(i == 1))
            call feature%kill
            call reference%kill
        enddo
        source_path = simple_abspath(string(SOURCE_STACK))
        call cline_make_pickrefs%set('prg',          'make_pickrefs')
        call cline_make_pickrefs%set('pickrefs',     source_path)
        call cline_make_pickrefs%set('smpd',         SMPD)
        call cline_make_pickrefs%set('nrots',        NROTS)
        call cline_make_pickrefs%set('mirr',         'yes')
        call cline_make_pickrefs%set('trust_header', 'yes')
        call cline_make_pickrefs%set('ncls',         0)
        call cline_make_pickrefs%set('nthr',         1)
        call cline_make_pickrefs%set('mkdir',        'yes')
        call cline_make_pickrefs%set('dir_exec',     TEST_OUTDIR)
        call xmake_pickrefs%execute(cline_make_pickrefs)
        ! the commander works in its own directory
        call simple_getcwd(output_dir)
        output_path  = filepath(output_dir, OUTPUT_STACK)
        moldiam_path = filepath(output_dir, STREAM_MOLDIAM)
        ldim = 0
        call assert_true(file_exists(output_path), 'the picking-reference stack exists')
        if( file_exists(output_path) )then
            call find_ldim_nptcls(output_path, ldim, nrefs)
            call assert_int(NSOURCE_REFS * NROTS * 2, nrefs, 'every source image in every rotation, mirrored and not')
            call assert_true(ldim(1) > 0 .and. ldim(1) == ldim(2) .and. ldim(1) <= SOURCE_BOX, &
                &'the references are square and no larger than the source box')
            ! 0.01 A: slack, not derived
            call assert_real(SMPD, find_img_smpd(output_path), 0.01, 'the references keep the source sampling')
        endif
        call assert_true(file_exists(moldiam_path), 'the diameter metadata exists')
        if( file_exists(moldiam_path) )then
            call moldiam_meta%new(1, .false.)
            call moldiam_meta%read(moldiam_path)
            l_fields = moldiam_meta%isthere(1, 'diam_max')     .and. moldiam_meta%isthere(1, 'mskdiam') .and. &
                      &moldiam_meta%isthere(1, 'box_for_pick') .and. moldiam_meta%isthere(1, 'box_for_extract')
            call assert_true(l_fields, 'the diameter metadata holds diam_max, mskdiam, box_for_pick, box_for_extract')
            if( l_fields )then
                diam_max        = moldiam_meta%get(1, 'diam_max')
                mskdiam         = moldiam_meta%get(1, 'mskdiam')
                box_for_pick    = moldiam_meta%get_int(1, 'box_for_pick')
                box_for_extract = moldiam_meta%get_int(1, 'box_for_extract')
                call assert_true(diam_max > 0., 'diam_max is positive')
                call assert_true(mskdiam  > 0., 'mskdiam is positive')
                call assert_int(ldim(1), box_for_pick, 'box_for_pick is the reference box')
                call assert_true(box_for_extract >= box_for_pick, 'box_for_extract is at least box_for_pick')
            endif
            call moldiam_meta%kill
        endif
        call assert_true(file_exists(filepath(output_dir, SOURCE_PREVIEW)), 'the source preview exists')
        call assert_true(file_exists(filepath(output_dir, FINISHED_FILE)),  'the completion marker exists')
        call cline_make_pickrefs%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_make_pickrefs_expansion

    ! What extraction and the pick-and-extract job refuse before any work: a box that is zero, under the smallest
    ! box or odd, and a micrograph whose size or sampling is not that of the job's first
    subroutine test_extraction_refusals()
        use simple_extract_strategy, only: extract_box_fault, mic_geometry_fault
        integer, parameter :: LDIM(3) = [256, 256, 1], LDIM_SMALL(3) = [128, 256, 1]
        write(*,'(A)') 'test_extraction_refusals'
        call assert_true(len(extract_box_fault(64)) == 0, 'an even box of 64 is taken')
        call assert_true(len(extract_box_fault(26)) == 0, 'the smallest box is taken')
        call assert_true(len(extract_box_fault(0))  > 0,  'a box of zero is refused')
        call assert_true(len(extract_box_fault(24)) > 0,  'an even box under the smallest is refused')
        call assert_true(len(extract_box_fault(65)) > 0,  'an odd box is refused')
        call assert_true(len(mic_geometry_fault(LDIM, LDIM, 2., 2.)) == 0, 'a micrograph like the first is taken')
        call assert_true(len(mic_geometry_fault(LDIM_SMALL, LDIM, 2., 2.)) > 0, 'a smaller micrograph after a larger is refused')
        call assert_true(len(mic_geometry_fault(LDIM, LDIM_SMALL, 2., 2.)) > 0, 'a larger micrograph after a smaller is refused')
        call assert_true(len(mic_geometry_fault(LDIM, LDIM, 1., 2.)) > 0, 'another sampling at the same size is refused')
    end subroutine test_extraction_refusals

    ! pick_extract, as the stream's reference-picking stage runs it on one micrograph: three
    ! copies of an asymmetric reference on weak noise in a 256^2 micrograph are picked and
    ! extracted: the micrograph kept, three particles in the micrograph record, the 2D and 3D
    ! particle segments and the extracted stack (64^2, source sampling, finite non-zero data),
    ! the box file and the thumbnail. nboxes_max=3 caps the picks at the number asserted, so the
    ! count cannot catch over-picking; every recovered centre must also match a distinct planted
    ! particle centre within POSITION_TOL pixels.
    subroutine test_pick_extract_three_particles()
        use simple_commanders_pick, only: commander_pick_extract
        character(len=*),  parameter   :: MICROGRAPH_FILE                 = 'synthetic_micrograph.mrc'
        character(len=*),  parameter   :: PICKREFS_FILE                   = 'synthetic_pickrefs.mrcs'
        character(len=*),  parameter   :: TEST_PROJFILE                   = 'test_pick_extract.simple'
        real,              parameter   :: SMPD                            = 2.0
        integer,           parameter   :: MICROGRAPH_BOX                  = 256
        integer,           parameter   :: PICKREF_BOX                     = 64
        integer,           parameter   :: EXTRACT_BOX                     = 64
        integer,           parameter   :: NPARTICLES                      = 3
        integer,           parameter   :: PARTICLE_CORNERS(2, NPARTICLES) = reshape([32, 32, 160, 40, 96, 152], [2, NPARTICLES])
        real,              parameter   :: POSITION_TOL                    = 4.0
        class(cmdline),    allocatable :: cline_pick_extract
        class(sp_project), allocatable :: result
        type(commander_pick_extract) :: xpick_extract
        type(image)                  :: micrograph, reference, extracted
        type(string)                 :: cwd_saved, fixture_root, micrograph_path, pickrefs_path
        type(string)                 :: project_path, boxfile_path, thumbnail_path, stack_path
        integer                      :: i, nfail0, npicked, nimages, ldim(3)
        real                         :: extracted_variance, picked_centres(2, NPARTICLES)
        allocate(cline_pick_extract, result)
        write(*,'(A)') 'test_pick_extract_three_particles'
        nfail0 = tests_failed
        call enter_fixture('test_pick_extract', cwd_saved, fixture_root)
        ! an asymmetric reference, three exact copies on a weak-noise micrograph
        call make_asymmetric_reference(reference, PICKREF_BOX, SMPD)
        call reference%write(string(PICKREFS_FILE), 1, del_if_exists=.true.)
        call set_fixed_seed(20261231)
        call plant_copies(micrograph, MICROGRAPH_BOX, SMPD, 0.02, reference, PARTICLE_CORNERS)
        call micrograph%write(string(MICROGRAPH_FILE), 1, del_if_exists=.true.)
        call reference%kill
        call micrograph%kill
        micrograph_path = simple_abspath(string(MICROGRAPH_FILE))
        pickrefs_path   = simple_abspath(string(PICKREFS_FILE))
        project_path = filepath(fixture_root, TEST_PROJFILE)
        call write_one_micrograph_project(project_path, micrograph_path, MICROGRAPH_BOX, SMPD)
        call cline_pick_extract%set('prg',          'pick_extract')
        call cline_pick_extract%set('projfile',     project_path)
        call cline_pick_extract%set('pickrefs',     pickrefs_path)
        call cline_pick_extract%set('dir',          fixture_root)
        call cline_pick_extract%set('stream',       'yes')
        call cline_pick_extract%set('extract',      'yes')
        call cline_pick_extract%set('picker',       'new')
        call cline_pick_extract%set('pcontrast',    'white')
        call cline_pick_extract%set('pick_roi',     'no')
        call cline_pick_extract%set('backgr_subtr', 'no')
        call cline_pick_extract%set('nboxes_max',   NPARTICLES)
        call cline_pick_extract%set('box_extract',  EXTRACT_BOX)
        call cline_pick_extract%set('fromp',        1)
        call cline_pick_extract%set('top',          1)
        call cline_pick_extract%set('nthr',         1)
        call cline_pick_extract%set('mkdir',        'no')
        call xpick_extract%execute(cline_pick_extract)
        call simple_chdir(fixture_root)
        call assert_true(file_exists(project_path), 'the output project exists')
        if( file_exists(project_path) )then
            call result%read(project_path)
            call assert_int(1, result%os_mic%get_noris(), 'the project holds the micrograph')
            if( result%os_mic%get_noris() == 1 )then
                call assert_int(1, result%os_mic%get_state(1), 'the micrograph is kept')
                npicked = result%os_mic%get_int(1, 'nptcls')
                call assert_int(NPARTICLES, npicked, 'three particles are picked')
                boxfile_path   = result%os_mic%get_str(1, 'boxfile')
                thumbnail_path = result%os_mic%get_str(1, 'thumb_den')
                call assert_true(file_exists(boxfile_path),   'the box file exists')
                call assert_true(file_exists(thumbnail_path), 'the density thumbnail exists')
                call assert_int(npicked, result%os_ptcl2D%get_noris(), 'one 2D particle record per pick')
                call assert_int(npicked, result%os_ptcl3D%get_noris(), 'one 3D particle record per pick')
                call assert_int(1, result%os_stk%get_noris(), 'one extracted stack record')
                if( result%os_ptcl2D%get_noris() == NPARTICLES )then
                    do i = 1, NPARTICLES
                        ! Both APIs store window corners; compare their centres when the boxes differ.
                        picked_centres(:, i) = [result%os_ptcl2D%get(i, 'xpos'), result%os_ptcl2D%get(i, 'ypos')] &
                            &+ 0.5 * real(EXTRACT_BOX)
                    enddo
                    call assert_int(NPARTICLES, count_matches(picked_centres, real(PARTICLE_CORNERS) + 0.5 * real(PICKREF_BOX),&
                        &POSITION_TOL), 'the three picks match the three planted particle positions')
                endif
                if( result%os_stk%get_noris() == 1 )then
                    stack_path = result%os_stk%get_str(1, 'stk')
                    call assert_true(file_exists(stack_path), 'the extracted stack exists')
                    if( file_exists(stack_path) )then
                        call find_ldim_nptcls(stack_path, ldim, nimages)
                        call assert_int(npicked, nimages, 'one extracted image per pick')
                        call assert_true(all(ldim(1:2) == [EXTRACT_BOX, EXTRACT_BOX]), 'the extracted particles are 64^2')
                        ! 0.01 A: slack, not derived
                        call assert_real(SMPD, find_img_smpd(stack_path), 0.01, 'extraction keeps the sampling')
                        if( nimages >= 1 .and. all(ldim(1:2) == [EXTRACT_BOX, EXTRACT_BOX]) )then
                            call extracted%new([EXTRACT_BOX, EXTRACT_BOX, 1], SMPD, wthreads=.false.)
                            call extracted%read(stack_path, 1)
                            extracted_variance = extracted%variance()
                            call assert_true(ieee_is_finite(extracted_variance) .and. extracted_variance > TINY, &
                                &'the first extracted particle holds finite, non-constant data')
                            call extracted%kill
                        endif
                    endif
                endif
            endif
            call result%kill
        endif
        call cline_pick_extract%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_pick_extract_three_particles

    ! Reference picking as the stream runs it, uncapped: 5 x 5 copies of the reference 72 pixels apart on weak
    ! noise (384^2, 2 A). One pick a copy, each centre (corner plus half the box) on a distinct copy, and a box
    ! at least twice the reference's (the written box is the larger magic size of twice the diameter).
    subroutine test_refpick_planted_copies()
        use simple_commanders_pick, only: commander_pick_extract
        character(len=*), parameter :: MICROGRAPH_FILE = 'planted_copies.mrc'
        character(len=*), parameter :: PICKREFS_FILE   = 'planted_pickrefs.mrcs'
        character(len=*), parameter :: TEST_PROJFILE   = 'test_refpick.simple'
        real,             parameter :: SMPD            = 2.0
        integer,          parameter :: MICROGRAPH_BOX  = 384
        integer,          parameter :: PICKREF_BOX     = 64
        integer,          parameter :: NSIDE           = 5
        integer,          parameter :: NPARTICLES      = NSIDE**2
        integer,          parameter :: SPACING         = 72
        ! 8 A: two pixels of the coarse 4 A grid
        real,              parameter   :: POSITION_TOL = 4.0
        class(cmdline),    allocatable :: cline_pick
        class(sp_project), allocatable :: result
        type(commander_pick_extract) :: xpick_extract
        type(image)                  :: micrograph, reference
        type(string)                 :: cwd_saved, fixture_root, project_path, boxfile_path
        real, allocatable :: boxes(:,:)
        integer :: nfail0, ix, iy, corners(2, NPARTICLES)
        allocate(cline_pick, result)
        write(*,'(A)') 'test_refpick_planted_copies'
        ! a grid moved off its rows and columns by a few pixels
        do iy = 0, NSIDE - 1
            do ix = 0, NSIDE - 1
                corners(:, 1 + ix + NSIDE * iy) = [12 + SPACING * ix + mod(3 * iy, 7), 12 + SPACING * iy + mod(5 * ix, 7)]
            enddo
        enddo
        nfail0 = tests_failed
        call enter_fixture('test_refpick_planted', cwd_saved, fixture_root)
        call make_asymmetric_reference(reference, PICKREF_BOX, SMPD)
        call reference%write(string(PICKREFS_FILE), 1, del_if_exists=.true.)
        call set_fixed_seed(20261232)
        call plant_copies(micrograph, MICROGRAPH_BOX, SMPD, 0.02, reference, corners)
        call micrograph%write(string(MICROGRAPH_FILE), 1, del_if_exists=.true.)
        call reference%kill
        call micrograph%kill
        project_path = filepath(fixture_root, TEST_PROJFILE)
        call write_one_micrograph_project(project_path, simple_abspath(string(MICROGRAPH_FILE)), MICROGRAPH_BOX, SMPD)
        call cline_pick%set('prg',          'pick_extract')
        call cline_pick%set('projfile',     project_path)
        call cline_pick%set('pickrefs',     simple_abspath(string(PICKREFS_FILE)))
        call cline_pick%set('dir',          fixture_root)
        call cline_pick%set('stream',       'yes')
        call cline_pick%set('extract',      'no')
        call cline_pick%set('picker',       'new')
        call cline_pick%set('pcontrast',    'white')
        call cline_pick%set('pick_roi',     'no')
        call cline_pick%set('backgr_subtr', 'no')
        call cline_pick%set('fromp',        1)
        call cline_pick%set('top',          1)
        call cline_pick%set('nthr',         1)
        call cline_pick%set('mkdir',        'no')
        call xpick_extract%execute(cline_pick)
        call simple_chdir(fixture_root)
        call result%read_segment('mic', project_path)
        call assert_int(NPARTICLES, result%os_mic%get_int(1, 'nptcls'), 'one pick per planted copy, no more')
        boxfile_path = result%os_mic%get_str(1, 'boxfile')
        call assert_true(file_exists(boxfile_path), 'the box file exists')
        if( file_exists(boxfile_path) )then
            call read_boxfile(boxfile_path, boxes)
            call assert_int(NPARTICLES, size(boxes, 2), 'the box file holds one line per pick')
            call assert_true(all(nint(boxes(3,:)) >= 2 * PICKREF_BOX), 'the box is at least twice the reference box')
            call assert_int(NPARTICLES, count_matches(boxes(1:2,:) + 0.5 * boxes(3:4,:),&
                &real(corners) + 0.5 * real(PICKREF_BOX), POSITION_TOL), 'every pick is on a distinct planted copy')
        endif
        call result%kill
        call cline_pick%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_refpick_planted_copies

    ! The job with the region of interest: copies on noise, ice in the lower left, carbon on the right; no pick on the
    ! ice or inside the carbon (flagged by patches, whose edges move by half a patch), the copies clear of both picked
    ! and every pick extracted
    subroutine test_pick_extract_region_of_interest()
        use simple_commanders_pick, only: commander_pick_extract
        character(len=*),  parameter   :: MICROGRAPH_FILE = 'planted_regions.mrc'
        character(len=*),  parameter   :: PICKREFS_FILE   = 'planted_regions_pickrefs.mrcs'
        character(len=*),  parameter   :: TEST_PROJFILE   = 'test_pick_roi.simple'
        real,              parameter   :: SMPD            = 1.6
        integer,           parameter   :: MICROGRAPH_BOX  = 640
        integer,           parameter   :: PICKREF_BOX     = 64
        integer,           parameter   :: NSIDE           = 8
        integer,           parameter   :: SPACING         = 75  ! ten steps of the coarse grid, 7.5 pixels each
        integer,           parameter   :: CARBON_FROM     = 460 ! the carbon's first column and the ice's first row,
        integer,           parameter   :: ICE_FROM        = 385 ! both between copies (pixels, base 0)
        integer,           parameter   :: ICE_REACH       = 136 ! an ice tile, 128 pixels of 1.7 A
        integer,           parameter   :: CARBON_REACH    = 160 ! a carbon patch, 64 pixels of 4 A
        real,              parameter   :: NOISE_SDEV      = 0.5
        real,              parameter   :: POSITION_TOL    = 4.0 ! 6.4 A, four pixels
        class(cmdline),    allocatable :: cline_pick
        class(sp_project), allocatable :: result
        type(commander_pick_extract) :: xpick_extract
        type(image)                  :: micrograph, reference, noise
        type(string)                 :: cwd_saved, fixture_root, project_path, boxfile_path, stack_path
        real, allocatable :: rmat(:,:,:), nmat(:,:,:), boxes(:,:), picked(:,:), corner(:,:)
        logical :: clear(NSIDE**2)
        integer :: nfail0, x, ix, iy, i, npicked, nimages, ldim(3), corners(2, NSIDE**2)
        allocate(cline_pick, result)
        write(*,'(A)') 'test_pick_extract_region_of_interest'
        do iy = 0, NSIDE - 1
            do ix = 0, NSIDE - 1
                corners(:, 1 + ix + NSIDE * iy) = [15 + SPACING * ix, 15 + SPACING * iy]
            enddo
        enddo
        clear = corners(1,:) + PICKREF_BOX <= CARBON_FROM - CARBON_REACH .and.&
               &corners(2,:) + PICKREF_BOX <= ICE_FROM - ICE_REACH
        nfail0 = tests_failed
        call enter_fixture('test_pick_roi', cwd_saved, fixture_root)
        call make_asymmetric_reference(reference, PICKREF_BOX, SMPD)
        call reference%write(string(PICKREFS_FILE), 1, del_if_exists=.true.)
        call set_fixed_seed(20270107)
        call plant_copies(micrograph, MICROGRAPH_BOX, SMPD, 0., reference, corners)
        call noise%new([MICROGRAPH_BOX, MICROGRAPH_BOX, 1], SMPD, wthreads=.false.)
        call noise%gauran(0., 1.)
        call noise%bp(0., 8.)
        call noise%norm
        nmat = NOISE_SDEV * noise%get_rmat()
        nmat(CARBON_FROM+1:MICROGRAPH_BOX,:MICROGRAPH_BOX,1) = 4. * nmat(CARBON_FROM+1:MICROGRAPH_BOX,:MICROGRAPH_BOX,1)
        nmat(:CARBON_FROM,ICE_FROM+1:MICROGRAPH_BOX,1)       = 2. * nmat(:CARBON_FROM,ICE_FROM+1:MICROGRAPH_BOX,1)
        rmat = micrograph%get_rmat()
        rmat(:MICROGRAPH_BOX,:MICROGRAPH_BOX,1) = rmat(:MICROGRAPH_BOX,:MICROGRAPH_BOX,1) + nmat(:MICROGRAPH_BOX,:MICROGRAPH_BOX,1)
        do x = 1, CARBON_FROM
            rmat(x,ICE_FROM+1:MICROGRAPH_BOX,1) = rmat(x,ICE_FROM+1:MICROGRAPH_BOX,1) +&
                &3. * cos(2. * acos(-1.) * real(x) * SMPD / 3.7)
        enddo
        call micrograph%set_rmat(rmat, .false.)
        call micrograph%write(string(MICROGRAPH_FILE), 1, del_if_exists=.true.)
        call reference%kill
        call noise%kill
        call micrograph%kill
        project_path = filepath(fixture_root, TEST_PROJFILE)
        call write_one_micrograph_project(project_path, simple_abspath(string(MICROGRAPH_FILE)), MICROGRAPH_BOX, SMPD)
        call cline_pick%set('prg',          'pick_extract')
        call cline_pick%set('projfile',     project_path)
        call cline_pick%set('pickrefs',     simple_abspath(string(PICKREFS_FILE)))
        call cline_pick%set('dir',          fixture_root)
        call cline_pick%set('stream',       'yes')
        call cline_pick%set('extract',      'yes')
        call cline_pick%set('picker',       'new')
        call cline_pick%set('pcontrast',    'white')
        call cline_pick%set('pick_roi',     'yes')
        call cline_pick%set('backgr_subtr', 'no')
        call cline_pick%set('fromp',        1)
        call cline_pick%set('top',          1)
        call cline_pick%set('nthr',         1)
        call cline_pick%set('mkdir',        'no')
        call xpick_extract%execute(cline_pick)
        call simple_chdir(fixture_root)
        call result%read(project_path)
        npicked = result%os_mic%get_int(1, 'nptcls')
        boxfile_path = result%os_mic%get_str(1, 'boxfile')
        call assert_true(file_exists(boxfile_path), 'the box file exists')
        if( file_exists(boxfile_path) )then
            call read_boxfile(boxfile_path, boxes)
            picked = boxes(1:2,:) + 0.5 * boxes(3:4,:)
            ! the picker masks a position by its window's corner
            corner = picked - 0.5 * real(PICKREF_BOX)
            call assert_int(0, count((corner(2,:) >= real(ICE_FROM) .and. corner(1,:) < real(CARBON_FROM)) .or.&
                &corner(1,:) >= real(CARBON_FROM + CARBON_REACH / 2)),&
                &'no pick lies on the ice or further than half a carbon patch inside the carbon')
            call assert_int(count(clear), count_matches(picked, real(corners(:, pack([(i, i = 1, NSIDE**2)], clear)))&
                &+ 0.5 * real(PICKREF_BOX), POSITION_TOL), 'every copy clear of the ice and the carbon is picked')
        endif
        call assert_int(npicked, result%os_ptcl2D%get_noris(), 'one 2D particle record per pick')
        if( result%os_stk%get_noris() == 1 )then
            stack_path = result%os_stk%get_str(1, 'stk')
            call find_ldim_nptcls(stack_path, ldim, nimages)
            call assert_int(npicked, nimages, 'one extracted image per pick')
        else
            call assert_int(1, result%os_stk%get_noris(), 'one extracted stack record')
        endif
        call result%kill
        call cline_pick%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_pick_extract_region_of_interest

    ! Segmentation picking (pick_extract, picker=segdiam): nine dark discs of 100 to 200 A on noise (512^2, 2 A).
    ! Nine picks, each centre on a distinct disc, and each written diameter, plus the 16 A that two one-pixel
    ! erosions at 4 A take off it, within DIAM_TOL of the planted one.
    subroutine test_segdiam_pick_planted_discs()
        use simple_commanders_pick, only: commander_pick_extract
        character(len=*), parameter :: MICROGRAPH_FILE = 'planted_discs.mrc'
        character(len=*), parameter :: TEST_PROJFILE   = 'test_segdiam.simple'
        real,             parameter :: SMPD            = 2.0
        integer,          parameter :: MICROGRAPH_BOX  = 512
        integer,          parameter :: NDISCS          = 9
        real,             parameter :: CENTRES(2, NDISCS) = reshape([96.,96., 256.,90., 410.,100., 100.,260.,&
                                                                    &250.,256., 416.,250., 90.,410., 262.,420.,&
                                                                    &412.,414.], [2, NDISCS])
        real,             parameter :: DIAMS(NDISCS) = [100., 120., 140., 160., 180., 200., 130., 150., 170.]
        real,             parameter :: EROSION       = 16. ! A: one pixel of 4 A off each side, twice
        ! 8 A: two pixels of the 4 A grid the picker segments on
        real,              parameter   :: POSITION_TOL = 4.0
        real,              parameter   :: DIAM_TOL     = 8.0 ! A, two pixels of the same grid
        class(cmdline),    allocatable :: cline_pick
        class(sp_project), allocatable :: result
        type(commander_pick_extract) :: xpick_extract
        type(image)                  :: micrograph
        type(string)                 :: cwd_saved, fixture_root, project_path, boxfile_path
        real, allocatable :: boxes(:,:), picked(:,:)
        integer :: nfail0, i, j, nmatched
        allocate(cline_pick, result)
        write(*,'(A)') 'test_segdiam_pick_planted_discs'
        nfail0 = tests_failed
        call enter_fixture('test_segdiam_planted', cwd_saved, fixture_root)
        call set_fixed_seed(20261233)
        call plant_discs(micrograph, MICROGRAPH_BOX, SMPD, 1.0, 1.0, CENTRES, DIAMS)
        call micrograph%write(string(MICROGRAPH_FILE), 1, del_if_exists=.true.)
        call micrograph%kill
        project_path = filepath(fixture_root, TEST_PROJFILE)
        call write_one_micrograph_project(project_path, simple_abspath(string(MICROGRAPH_FILE)), MICROGRAPH_BOX, SMPD)
        call cline_pick%set('prg',         'pick_extract')
        call cline_pick%set('projfile',    project_path)
        call cline_pick%set('dir',         fixture_root)
        call cline_pick%set('stream',      'yes')
        call cline_pick%set('extract',     'no')
        call cline_pick%set('picker',      'segdiam')
        call cline_pick%set('moldiam_max', 300.)
        call cline_pick%set('pcontrast',   'black')
        call cline_pick%set('fromp',       1)
        call cline_pick%set('top',         1)
        call cline_pick%set('nthr',        1)
        call cline_pick%set('mkdir',       'no')
        call xpick_extract%execute(cline_pick)
        call simple_chdir(fixture_root)
        call result%read_segment('mic', project_path)
        call assert_int(NDISCS, result%os_mic%get_int(1, 'nptcls'), 'one pick per planted disc, no more')
        boxfile_path = result%os_mic%get_str(1, 'boxfile')
        call assert_true(file_exists(boxfile_path), 'the box file exists')
        if( file_exists(boxfile_path) )then
            call read_boxfile(boxfile_path, boxes)
            call assert_int(NDISCS, size(boxes, 2), 'the box file holds one line per pick')
            picked = boxes(1:2,:) + 0.5 * boxes(3:4,:)
            call assert_int(NDISCS, count_matches(picked, CENTRES, POSITION_TOL),&
                &'every pick is on a distinct planted disc')
            ! the diameter of the pick on each disc
            nmatched = 0
            do i = 1, NDISCS
                do j = 1, size(picked, 2)
                    if( norm2(picked(:,j) - CENTRES(:,i)) > POSITION_TOL ) cycle
                    if( abs(boxes(5,j) + EROSION - DIAMS(i)) <= DIAM_TOL ) nmatched = nmatched + 1
                enddo
            enddo
            call assert_int(NDISCS, nmatched, 'every disc is picked with its diameter')
        endif
        call result%kill
        call cline_pick%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_segdiam_pick_planted_discs

    ! The preprocessing's first picks hand the initial analysis their result in each micrograph's row, four planted
    ! micrographs of 4 A: discs of 80 to 140 A (picks), carbon over every bright part (no component), carbon over more
    ! than 98 % (rejected), a constant one (empty). p03's picker takes the rows as picked, and the same rows as a project
    ! written before mic_ndiam holds them
    subroutine test_first_picks_handed_on()
        use simple_mini_stream_utils, only: segdiampick_preprocess
        integer,           parameter   :: NMICS = 4, BOX = 256
        real,              parameter   :: SMPD = 4.
        character(len=*),  parameter   :: NAMES(NMICS) = [character(len=14) :: 'first_discs', 'first_partial',&
                                                          &'first_carbon', 'first_constant']
        real,              parameter   :: CENTRES(2,4) = reshape([64.,64., 190.,70., 70.,188., 186.,186.], [2,4])
        class(sp_project), allocatable :: proj, proj_old
        type(image)  :: mic
        type(string) :: cwd_saved, fixture_root, project_path, outdir
        integer      :: nfail0, imic, ldim(3)
        allocate(proj)
        write(*,'(A)') 'test_first_picks_handed_on'
        nfail0 = tests_failed
        call enter_fixture('test_first_picks', cwd_saved, fixture_root)
        call set_fixed_seed(20270113)
        call plant_discs(mic, BOX, SMPD, 0.2, 1., CENTRES, [80., 100., 120., 140.])
        call mic%write(string(trim(NAMES(1))//'_intg.mrc'), 1, del_if_exists=.true.)
        call set_fixed_seed(20270133)
        call plant_carbon(mic, 512)
        call mic%write(string(trim(NAMES(2))//'_intg.mrc'), 1, del_if_exists=.true.)
        call set_fixed_seed(20270121)
        call plant_carbon(mic, 768)
        call mic%write(string(trim(NAMES(3))//'_intg.mrc'), 1, del_if_exists=.true.)
        call mic%new([BOX, BOX, 1], SMPD, wthreads=.false.)
        mic = 1.
        call mic%write(string(trim(NAMES(4))//'_intg.mrc'), 1, del_if_exists=.true.)
        call mic%kill
        call proj%os_mic%new(NMICS, is_ptcl=.false.)
        do imic = 1, NMICS
            ldim = [BOX, BOX, 1]
            if( imic == 2 ) ldim = [512, 512, 1]
            if( imic == 3 ) ldim = [768, 768, 1]
            call proj%os_mic%set(imic, 'intg',    simple_abspath(string(trim(NAMES(imic))//'_intg.mrc')))
            call proj%os_mic%set(imic, 'imgkind', 'mic')
            call proj%os_mic%set(imic, 'state',   1.0)
            call proj%os_mic%set(imic, 'xdim',    real(ldim(1)))
            call proj%os_mic%set(imic, 'ydim',    real(ldim(2)))
            call proj%os_mic%set(imic, 'smpd',    SMPD)
        enddo
        project_path = filepath(fixture_root, 'first_picks.simple')
        call proj%update_projinfo(project_path)
        outdir = fixture_root
        call segdiampick_preprocess(proj, 'black', outdir, 1, 1)
        call assert_int(4, proj%os_mic%get_int(1, 'mic_ndiam'), 'the discs: their four diameters counted')
        call assert_true(proj%os_mic%isthere(1, 'mic_den') .and. proj%os_mic%isthere(1, 'mic_bin') .and.&
            &proj%os_mic%isthere(1, 'mic_diam'), 'the discs: their images and their diameters'' file named')
        do imic = 2,3
            call assert_true(proj%os_mic%isthere(imic, 'mic_ndiam'), 'no component and carbon: picked')
            if( proj%os_mic%isthere(imic, 'mic_ndiam') )then
                call assert_int(0, proj%os_mic%get_int(imic, 'mic_ndiam'), 'no component and carbon: no diameter')
            endif
        enddo
        call assert_true(proj%os_mic%isthere(2, 'mic_den') .and. .not. proj%os_mic%isthere(2, 'mic_diam'),&
            &'no component: the images named, no diameters'' file')
        call assert_true(.not. proj%os_mic%isthere(3, 'mic_den') .and. .not. proj%os_mic%isthere(3, 'mic_bin'),&
            &'rejected for carbon: no image named, for none was written')
        call assert_true(file_exists(proj%os_mic%get_str(2, 'mic_den')), 'the images named exist')
        call assert_true(.not. file_exists(filepath(outdir, append2basename(string(trim(NAMES(3))//'_intg.mrc'),&
            &DEN_SUFFIX))), 'those of the carbon were not written')
        call assert_true(proj%os_mic%get_state(4) == 0 .and. .not. proj%os_mic%isthere(4, 'mic_ndiam'),&
            &'an empty micrograph: state 0, not picked')
        call proj%write(project_path)
        ! the same rows as a project written before mic_ndiam holds them: the images named whenever a micrograph was not
        ! empty, carbon or not
        allocate(proj_old)
        call proj_old%read(project_path)
        do imic = 1, NMICS - 1
            call proj_old%os_mic%delete_entry(imic, 'mic_ndiam')
        enddo
        call proj_old%os_mic%set(3, 'mic_den', filepath(outdir, append2basename(string(trim(NAMES(3))//'_intg.mrc'),&
            &DEN_SUFFIX)))
        call proj_old%os_mic%set(3, 'mic_bin', filepath(outdir, append2basename(string(trim(NAMES(3))//'_intg.mrc'),&
            &BIN_SUFFIX)))
        call proj_old%update_projinfo(filepath(fixture_root, 'first_picks_old.simple'))
        call proj_old%write(filepath(fixture_root, 'first_picks_old.simple'))
        ! p03 takes the rows as picked, in either form: without their micrographs it could not pick them again
        do imic = 1, NMICS
            call del_file(trim(NAMES(imic))//'_intg.mrc')
        enddo
        call take_first_picks(proj, 'as written')
        call take_first_picks(proj_old, 'written before mic_ndiam')
        call proj_old%kill
        call proj%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)
    end subroutine test_first_picks_handed_on

    ! p03's pick of the project of test_first_picks_handed_on, whose micrographs are gone: the one with picks is kept
    ! without the keys of the hand-off, and each line of its box file is a pick of its diameters' file, on the common
    ! box, the centre kept, with the diameter of the file; the others go
    subroutine take_first_picks( proj, what )
        use simple_segdiam_bin_picker, only: segdiam_bin_picker
        class(sp_project), intent(inout) :: proj
        character(len=*),  intent(in)    :: what
        class(segdiam_bin_picker), allocatable :: picker
        real,                      allocatable :: first(:,:), kept(:,:)
        type(string) :: boxfile_path
        integer      :: i, j, nfound
        allocate(picker)
        call read_boxfile(proj%os_mic%get_str(1, 'mic_diam'), first)
        call picker%new()
        call picker%pick(proj, 'black', proj%os_mic%get_noris())
        call assert_int(1, proj%os_mic%get_noris(), what//': the micrograph with picks is kept, the others go')
        if( proj%os_mic%get_noris() == 1 )then
            call assert_true(proj%os_mic%get_int(1, 'nptcls') > 0, what//': with its picks')
            call assert_true(.not. proj%os_mic%isthere(1, 'mic_ndiam') .and. .not. proj%os_mic%isthere(1, 'mic_den')&
                &.and. .not. proj%os_mic%isthere(1, 'mic_bin') .and. .not. proj%os_mic%isthere(1, 'mic_diam'),&
                &what//': the keys of the hand-off are taken out of its row')
            boxfile_path = proj%os_mic%get_str(1, 'boxfile')
            call assert_true(file_exists(boxfile_path), what//': its box file exists')
            if( file_exists(boxfile_path) )then
                call read_boxfile(boxfile_path, kept)
                call assert_int(proj%os_mic%get_int(1, 'nptcls'), size(kept,2), what//': a line a pick')
                nfound = 0
                do j = 1,size(kept,2)
                    if( nint(kept(3,j)) /= picker%get_box() ) cycle
                    do i = 1,size(first,2)
                        if( any(nint(kept(1:2,j)) + nint(kept(3,j)) / 2 /= nint(first(1:2,i)) + nint(first(3,i)) / 2) ) cycle
                        if( kept(5,j) == first(5,i) ) nfound = nfound + 1
                    enddo
                enddo
                call assert_int(size(kept,2), nfound, what//': each line a pick of the diameters'' file, on the common box')
                call del_file(boxfile_path)
            endif
        endif
        call picker%kill
    end subroutine take_first_picks

    ! mini_stream's picks (segdiampick_mics) are a selection of the first pass's: each line of its box file is a pick of
    ! the preprocessing's diameters' file of the same micrograph, with the diameter that file holds. Sixteen dark discs
    ! of 60 to 150 A on 810^2 pixels of 1.3 A, which the segmentation takes at 3.99 A
    subroutine test_mini_stream_selection()
        use simple_mini_stream_utils, only: segdiampick_preprocess, segdiampick_mics
        character(len=*),  parameter   :: MICNAME = 'mini_discs_intg.mrc'
        integer,           parameter   :: BOX = 810, NDISCS = 16
        real,              parameter   :: SMPD = 1.3
        class(sp_project), allocatable :: proj, proj_first
        type(image)  :: mic
        type(string) :: cwd_saved, fixture_root, outdir
        real, allocatable :: centres(:,:), diams(:), first(:,:), kept(:,:)
        real    :: mskdiam
        integer :: nfail0, i, j, box_in_pix, mic_to, nfound
        allocate(proj, proj_first)
        write(*,'(A)') 'test_mini_stream_selection'
        nfail0 = tests_failed
        call enter_fixture('test_mini_selection', cwd_saved, fixture_root)
        allocate(centres(2,NDISCS), diams(NDISCS))
        do i = 1,NDISCS
            centres(:,i) = real([100 + 200 * mod(i - 1, 4), 100 + 200 * ((i - 1) / 4)])
            diams(i)     = 60. + 6. * real(i - 1)
        enddo
        call set_fixed_seed(20270141)
        call plant_discs(mic, BOX, SMPD, 0.2, 1., centres, diams)
        call mic%write(string(MICNAME), 1, del_if_exists=.true.)
        call mic%kill
        call one_micrograph(proj, 'mini.simple')
        call one_micrograph(proj_first, 'mini_first.simple')
        outdir = fixture_root
        call segdiampick_preprocess(proj_first, 'black', outdir, 1, 1)
        call assert_true(proj_first%os_mic%isthere(1, 'mic_diam'), 'the first pass picks the discs')
        mic_to = 1
        call segdiampick_mics(proj, 'black', mic_to, 0., box_in_pix, mskdiam)
        call assert_true(proj%os_mic%isthere(1, 'boxfile'), 'mini_stream keeps picks')
        if( proj%os_mic%isthere(1, 'boxfile') .and. proj_first%os_mic%isthere(1, 'mic_diam') )then
            call read_boxfile(proj_first%os_mic%get_str(1, 'mic_diam'), first)
            call read_boxfile(proj%os_mic%get_str(1, 'boxfile'), kept)
            nfound = 0
            do j = 1,size(kept,2)
                do i = 1,size(first,2)
                    if( any(nint(kept(1:2,j)) + nint(kept(3,j)) / 2 /= nint(first(1:2,i)) + nint(first(3,i)) / 2) ) cycle
                    if( kept(5,j) == first(5,i) ) nfound = nfound + 1
                enddo
            enddo
            call assert_int(size(kept,2), nfound, 'each of its picks is one of the first pass, with the diameter of its file')
        endif
        call proj%kill
        call proj_first%kill
        call leave_fixture(cwd_saved, fixture_root, nfail0)

    contains

        subroutine one_micrograph( p, projname )
            class(sp_project), intent(inout) :: p
            character(len=*),  intent(in)    :: projname
            call p%os_mic%new(1, is_ptcl=.false.)
            call p%os_mic%set(1, 'intg',    simple_abspath(string(MICNAME)))
            call p%os_mic%set(1, 'imgkind', 'mic')
            call p%os_mic%set(1, 'state',   1.0)
            call p%os_mic%set(1, 'xdim',    real(BOX))
            call p%os_mic%set(1, 'ydim',    real(BOX))
            call p%os_mic%set(1, 'smpd',    SMPD)
            call p%update_projinfo(filepath(fixture_root, projname))
            call p%write(filepath(fixture_root, projname))
        end subroutine one_micrograph

    end subroutine test_mini_stream_selection

    ! the single-micrograph project a stream pick_extract job receives
    subroutine write_one_micrograph_project( project_path, micrograph_path, box, smpd )
        class(string), intent(in) :: project_path, micrograph_path
        integer,       intent(in) :: box
        real,          intent(in) :: smpd
        class(sp_project), allocatable :: fixture
        allocate(fixture)
        call fixture%os_mic%new(1, is_ptcl=.false.)
        call fixture%os_mic%set(1, 'movie',     micrograph_path)
        call fixture%os_mic%set(1, 'intg',      micrograph_path)
        call fixture%os_mic%set(1, 'imgkind',   'mic')
        call fixture%os_mic%set(1, 'state',     1.0)
        call fixture%os_mic%set(1, 'importind', 1.0)
        call fixture%os_mic%set(1, 'xdim',      real(box))
        call fixture%os_mic%set(1, 'ydim',      real(box))
        call fixture%os_mic%set(1, 'nframes',   1.0)
        call fixture%os_mic%set(1, 'smpd',      smpd)
        call fixture%update_projinfo(project_path)
        call fixture%write(project_path)
        call fixture%kill
    end subroutine write_one_micrograph_project

    ! the lines of a box file as columns: x y box box and the picker's value
    subroutine read_boxfile( fname, boxes )
        use simple_nrtxtfile, only: nrtxtfile
        class(string),     intent(in)    :: fname
        real, allocatable, intent(inout) :: boxes(:,:)
        type(nrtxtfile) :: boxfile
        integer         :: i
        if( allocated(boxes) ) deallocate(boxes)
        call boxfile%new(fname, 1)
        allocate(boxes(boxfile%get_nrecs_per_line(), boxfile%get_ndatalines()), source=0.)
        do i = 1, size(boxes, 2)
            call boxfile%readNextDataLine(boxes(:,i))
        enddo
        call boxfile%kill
    end subroutine read_boxfile

end module simple_stream_tester
