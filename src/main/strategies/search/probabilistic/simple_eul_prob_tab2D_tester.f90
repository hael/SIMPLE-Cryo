!@descr: unit tests for the 2D probability tables: the pipeline's dense and sparse selection (simple_eul_prob_tab2D)
! Three particles and two classes through the pipeline's table (thread buffers, the batch's rows or candidate store,
! the draw at a sharp temperature): each particle gets its best class, distance, in-plane index, peak count and
! fraction, dense and sparse. The draw on synthetic tables with ties, flat and invalid rows. A student's teacher rows.
! The fill on the matching device (the benchmark's fill harness): its stand-in against the host's fill, the GPU
! against the stand-in, a class left out, refined poses against the host's kernel, a classic stage's score rows, the
! greedy search's poses and their commit.
module simple_eul_prob_tab2D_tester
use, intrinsic :: iso_fortran_env, only: int64
use simple_core_module_api
use simple_builder,            only: builder
use simple_parameters,         only: parameters
use simple_eul_prob_tab2D,     only: eul_prob_tab2D
use simple_eul_prob_tab_utils, only: prob_candidate, prob_row_record, inpl_quadrature, prob_insert_inpl, &
    &temperature_or_argmin
use simple_type_defs,          only: ptcl_ref
use simple_rnd,                only: seed_rnd_fixed, rnd_scope_key, rnd_draw_key, rnd_keyed, rnd_key, &
    &RND_PROG_REFINE2D, RND_PASS_ALIGN, RND_FAM_INPLQ, RND_FAM_ASSIGN
use simple_test_utils
use simple_compute_route,        only: gpu_route_built
use simple_gpu_device,           only: gpu_device
use simple_matcher_gpu_pass,     only: matcher_gpu_pass, poses2D_form
use simple_oris,                 only: oris
use simple_polar_matching_bench, only: polar_matching_bench, pmb_fill_result, compare_fill_results, kill_fill_result, &
    &pmb_fill_closeness, fill_results_closeness, PMB_NDIFF, PMB_DEVICE_MATCH_HOST, PMB_DEVICE_MATCH_GPU, PMB_ROUTE_2D_DENSE,&
    &PMB_ROUTE_2D_SPARSE
use simple_polarft_calc,         only: shift_ptcl2ref
use simple_strategy2D_alloc,     only: s2D, clean_strategy2D, prep_strategy2D_glob, prep_strategy2D_batch
use simple_strategy2D_greedy,    only: strategy2D_greedy
use simple_strategy2D_srch,      only: strategy2D_spec
use simple_strategy3D_alloc,     only: s3D, clean_strategy3D
implicit none
private
public :: run_all_eul_prob_tab2D_tests, run_all_eul_prob_tab2D_match_tests, run_all_eul_prob_tab2D_match_matrix_tests
#include "simple_local_flags.inc"

type(parameters), target :: params
type(builder),    target :: build
type(eul_prob_tab2D) :: table
integer, parameter :: NPTCLS        = 3, NCLASSES = 2
integer :: pinds(NPTCLS) = [10,20,30] ! project indices of the three particles
! the matching device's harness: classes enough for several refined pairs a particle; the GPU's particles and team
integer,          parameter :: NCLS_MATCH = 90, NCLS_MATCH_FAST = 40, NPTCLS_MATCH = 48, NTHR_MATCH = 4
! the changed-draw rule's cap a table
integer,          parameter :: CHANGED_PER_10000 = 10, CHANGED_SMALL = 2
! float32 against double: the bound of a row no search touched against the host's, and of a refined pair's loss
! against the host's kernel at the pair's pose
double precision, parameter :: CLOSE_TOL = 2.d-6
! the GPU's fill against the stand-in's: a refined shift and a shift width in pixels
double precision, parameter :: SHIFT_TOL = 2.d-5, WIDTH_TOL = 3.d-3
! a class's least loss from the device's row against the host's best score, in nats
double precision, parameter :: ROW_TOL_NATS = 4.d-4

contains

    subroutine run_all_eul_prob_tab2D_tests()
        write(*,'(A)') '**** running all 2D probability table tests ****'
        params%ncls         = NCLASSES
        params%npeaks_inpl  = NCLASSES
        params%l_doshift    = .false.
        params%prob_beta    = 1.
        call test_dense_batch()
        call test_dense_posterior_rows()
        call test_sparse_batch()
        call test_sparse_uneven_batches()
        call test_sparse_shared_best_class()
        call test_sparse_invalid_row()
        call test_dense_posterior_assignment()
        call test_sparse_posterior_assignment()
        call test_inpl_quadrature()
        call test_inpl_phase()
        call test_inpl_insert_channel()
        call table%kill
        call fix_test_seed()
    end subroutine run_all_eul_prob_tab2D_tests

    ! the fast gate's cases of the tables on the matching device: its stand-in
    subroutine run_all_eul_prob_tab2D_match_tests()
        write(*,'(A)') '**** running all 2D table tests on the matching device ****'
        call test_match_standin(PMB_ROUTE_2D_DENSE,  NCLS_MATCH_FAST, 6, .false.)
        call test_match_standin(PMB_ROUTE_2D_SPARSE, NCLS_MATCH_FAST, 6, .false.)
        call test_match_inactive_class(PMB_ROUTE_2D_DENSE)
        call test_match_inactive_class(PMB_ROUTE_2D_SPARSE)
        call test_match_refined_pose(PMB_ROUTE_2D_DENSE)
        call test_match_refined_pose(PMB_ROUTE_2D_SPARSE)
        call test_card_rows(PMB_DEVICE_MATCH_HOST, NCLS_MATCH_FAST, 12)
        call test_poses_form()
        call test_card_poses(PMB_DEVICE_MATCH_HOST, NCLS_MATCH_FAST, 12)
        call fix_test_seed()
    end subroutine run_all_eul_prob_tab2D_match_tests

    ! the nightly matrix: the stand-in at the size the counts are judged at, and the GPU where this process can use one
    subroutine run_all_eul_prob_tab2D_match_matrix_tests()
        write(*,'(A)') '**** running all 2D table matrix tests on the matching device ****'
        call test_match_standin(PMB_ROUTE_2D_DENSE,  NCLS_MATCH, NPTCLS_MATCH, .true.)
        call test_match_standin(PMB_ROUTE_2D_SPARSE, NCLS_MATCH, NPTCLS_MATCH, .true.)
        call test_match_gpu(PMB_ROUTE_2D_DENSE)
        call test_match_gpu(PMB_ROUTE_2D_SPARSE)
        call test_card_rows(PMB_DEVICE_MATCH_HOST, NCLS_MATCH, NPTCLS_MATCH)
        call test_card_poses(PMB_DEVICE_MATCH_HOST, NCLS_MATCH, NPTCLS_MATCH)
        if( gpu_usable() )then
            call test_card_rows(PMB_DEVICE_MATCH_GPU, NCLS_MATCH, NPTCLS_MATCH)
            call test_card_poses(PMB_DEVICE_MATCH_GPU, NCLS_MATCH, NPTCLS_MATCH)
        endif
        call fix_test_seed()
    end subroutine run_all_eul_prob_tab2D_match_matrix_tests

    ! whether this process can use a GPU with this build
    logical function gpu_usable()
        type(gpu_device) :: gpu
        gpu_usable = .false.
        if( .not. gpu_route_built() ) return
        call gpu%new
        gpu_usable = gpu%is_usable()
        call gpu%kill
    end function gpu_usable

    ! A 2D table's fill on the matching device's stand-in against the host's fill, planted particles: the same classes
    ! for every particle, an entry no search touched the host's. The searches differ by design: with particles enough
    ! (l_judge) the device finds the planted class no less often and is worse by a nat on the window no more often
    subroutine test_match_standin( route, ncls, nptcls, l_judge )
        integer, intent(in) :: route, ncls, nptcls
        logical, intent(in) :: l_judge
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result) :: cpu, card
        character(len=48)     :: label
        real                  :: best_cpu, best_card, dnats, worst
        integer               :: i, icls, nboth, nonly_cpu, nonly_card, nrows, nchanged, nrefined, nworse(2), nbetter(2), nkind(2)
        integer               :: ntrue(2), ik, itrue, nother
        logical               :: l_cpu, l_card, l_sparse
        l_sparse = route == PMB_ROUTE_2D_SPARSE
        write(label,'(A,I0,A,I0,A)') trim(merge('sparse', 'dense ', l_sparse))//', ', ncls, ' classes, ', nptcls, ' particles'
        write(*,'(A)') 'test_match_standin: '//trim(label)
        allocate(bench)
        call bench%new(ncls, 1, nptcls, 1, .true., .false., .false., 0, fills_route=route, device=PMB_DEVICE_MATCH_HOST,&
            &small=.true., planted=.true.)
        call bench%run_fill(1, nptcls, 1, cpu)
        call bench%run_fill(1, nptcls, 1, card, l_flow=.true.)
        nboth = 0; nonly_cpu = 0; nonly_card = 0; nrows = 0; nchanged = 0; nrefined = 0; nworse = 0; nbetter = 0; nkind = 0
        ntrue = 0; worst = 0.; nother = 0
        do i = 1, cpu%nptcls
            best_cpu  = huge(best_cpu)
            best_card = huge(best_card)
            do icls = 1, cpu%nrefs
                if( cpu%inpls(icls,i) > 0 .and. card%inpls(icls,i) > 0 )then
                    nboth     = nboth + 1
                    best_cpu  = min(best_cpu,  cpu%dists(icls,i))
                    best_card = min(best_card, card%dists(icls,i))
                    ! an entry with a shift is a refined one: the sparse harness gathers zero for the others
                    if( l_sparse )then
                        l_cpu  = any(cpu%shifts(:,icls,i)  /= 0.)
                        l_card = any(card%shifts(:,icls,i) /= 0.)
                    else
                        l_cpu  = all(cpu%shifts(:,icls,i)  < huge(1.))
                        l_card = all(card%shifts(:,icls,i) < huge(1.))
                    endif
                    if( l_card ) nrefined = nrefined + 1
                    if( mod(i,2) == 0 .and. l_cpu .and. .not. l_card ) nother = nother + 1
                    if( l_cpu .or. l_card ) cycle
                    nrows = nrows + 1
                    if( cpu%inpls(icls,i) /= card%inpls(icls,i) )then
                        nchanged = nchanged + 1
                    else
                        worst = max(worst, abs(cpu%dists(icls,i) - card%dists(icls,i)) / max(1., cpu%dists(icls,i)))
                    endif
                else if( cpu%inpls(icls,i) > 0 )then
                    nonly_cpu = nonly_cpu + 1
                else if( card%inpls(icls,i) > 0 )then
                    nonly_card = nonly_card + 1
                endif
            enddo
            ! the harness's even particles search the window, its odd ones, not yet centred, the disk
            ik        = merge(1, 2, mod(i,2) == 0)
            nkind(ik) = nkind(ik) + 1
            dnats     = (best_card - best_cpu) * cpu%temps(i)
            if( dnats >  1. ) nworse(ik)  = nworse(ik)  + 1
            if( dnats < -1. ) nbetter(ik) = nbetter(ik) + 1
            ! the planted class, as the harness plants it
            itrue = 1 + mod(7 * i, cpu%nrefs)
            if( minloc(cpu%dists(:,i),  dim=1) == itrue ) ntrue(1) = ntrue(1) + 1
            if( minloc(card%dists(:,i), dim=1) == itrue ) ntrue(2) = ntrue(2) + 1
        enddo
        write(*,'(A,I0,A,I0,A,I0,A,I0,A,I0,A,ES9.2,A,I0)') '    entries of both ', nboth, ', of the host''s fill alone ', nonly_cpu,&
            &', of the device''s alone ', nonly_card, '; no search touched ', nrows, ', other draws ', nchanged,&
            &', largest loss difference ', worst, '; refined on the device ', nrefined
        write(*,'(A,2(I0,A,I0,A,I0,A),I0,A,I0)') '    best entry worse, better by a nat: window ', nworse(1), ', ', nbetter(1), ' of ',&
            &nkind(1), '; disk ', nworse(2), ', ', nbetter(2), ' of ', nkind(2), '; best entry is the planted class: host ',&
            &ntrue(1), ', device ', ntrue(2)
        write(*,'(A,I0)') '    window particles'' entries the host refined and the device did not ', nother
        call assert_true(all(cpu%temps == card%temps), 'the temperatures are the host''s; '//trim(label))
        call assert_true(nboth > 0 .and. nrows > 0, 'entries were drawn; '//trim(label))
        call assert_true(nrefined > cpu%nptcls, 'every fitted pair that beats its entry is taken, more than one a particle; '//trim(label))
        call assert_int(0, nonly_cpu + nonly_card, 'both fills hold the same classes for every particle; '//trim(label))
        call assert_true(10000 * (nchanged - CHANGED_SMALL) <= CHANGED_PER_10000 * nrows,&
            &'an entry no search touched has the host''s drawn rotation but for the changed-draw rule; '//trim(label))
        call assert_true(dble(worst) <= CLOSE_TOL, 'and its loss within float32; '//trim(label))
        ! the device writes every search that beats the drawn loss, the host those that beat the origin's best as well
        if( l_sparse ) call assert_true(nother <= CHANGED_SMALL,&
            &'a window particle''s shifts are searched at the host''s classes, its best by the drawn loss; '//trim(label))
        if( l_judge )then
            call assert_true(nworse(1) <= nbetter(1), 'on the window the best entry is worse by a nat for no more particles than better; '//trim(label))
            ! the sparse fills search the same classes: their finds differ by the searches alone, by a sixteenth of the
            ! particles at most
            call assert_true(ntrue(2) + merge(cpu%nptcls / 16, 0, l_sparse) >= ntrue(1),&
                &'the best entry is the planted class for no fewer particles than the host''s; '//trim(label))
        endif
        call kill_fill_result(cpu)
        call kill_fill_result(card)
        call bench%kill
        deallocate(bench)
    end subroutine test_match_standin

    ! A 2D table's fill on the GPU's matching device (skipped without a usable one): the same bytes at one thread,
    ! again and at a team. Against the stand-in's table: the host's temperatures and seeds, draws within the
    ! changed-draw rule, the same refined entries and classes but for CHANGED_SMALL, numbers within the 3D fill's bounds
    subroutine test_match_gpu( route )
        integer, intent(in) :: route
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result)    :: host, one, again, team
        type(pmb_fill_closeness) :: close
        character(len=16)        :: label
        integer                  :: ndiff(PMB_NDIFF)
        label = merge('sparse', 'dense ', route == PMB_ROUTE_2D_SPARSE)
        if( .not. gpu_usable() )then
            write(*,'(A)') 'test_match_gpu, '//trim(label)//': skipped, no usable GPU in this build'
            return
        endif
        write(*,'(A)') 'test_match_gpu, '//trim(label)
        allocate(bench)
        call bench%new(NCLS_MATCH, 1, NPTCLS_MATCH, NTHR_MATCH, .true., .false., .false., 0, fills_route=route,&
            &device=PMB_DEVICE_MATCH_HOST, small=.true., planted=.true.)
        call bench%run_fill(1, NPTCLS_MATCH, 1, host, l_flow=.true.)
        call bench%kill
        call bench%new(NCLS_MATCH, 1, NPTCLS_MATCH, NTHR_MATCH, .true., .false., .false., 0, fills_route=route,&
            &device=PMB_DEVICE_MATCH_GPU, small=.true., planted=.true.)
        call bench%run_fill(1, NPTCLS_MATCH, 1, one, l_flow=.true.)
        call bench%run_fill(1, NPTCLS_MATCH, 1, again, l_flow=.true.)
        call bench%run_fill(NTHR_MATCH, NPTCLS_MATCH, 1, team, l_flow=.true.)
        call compare_fill_results(one, again, ndiff)
        call assert_true(all(ndiff == 0), 'the GPU''s table is the same bytes when run again; '//trim(label))
        call compare_fill_results(one, team, ndiff)
        call assert_true(all(ndiff == 0), 'the GPU''s table is the same bytes at one thread and at a team; '//trim(label))
        call compare_fill_results(host, one, ndiff)
        call fill_results_closeness(host, one, close)
        write(*,'(A,7(1X,I0),A,I0)') '    GPU against stand-in, entries differing (dists inpls shifts temps seeds assignment extras):',&
            &ndiff, ' of ', host%nentries
        write(*,'(A,4(1X,ES9.2),A,3(1X,I0))') '    largest differences (distance, refined shift, assignment, width):', close%dist, close%shift,&
            &close%assign, close%width, '; refined in one only, other class, other rotation assigned', close%nrows_refine,&
            &close%nassign_ref, close%nassign_inpl
        call assert_true(ndiff(4) == 0 .and. ndiff(5) == 0, 'temperatures and seeds are the host''s on either device; '//trim(label))
        call assert_true(close%nrows_inpl <= CHANGED_SMALL + (CHANGED_PER_10000 * host%nentries) / 10000,&
            &'the entries that differ between the devices are within the changed-draw rule''s cap; '//trim(label))
        call assert_true(close%nrows_refine <= CHANGED_SMALL, 'the devices refine the same pairs; '//trim(label))
        call assert_true(close%nassign_ref + close%nassign_inpl <= CHANGED_SMALL, 'the devices assign the same classes; '//trim(label))
        call assert_true(max(close%dist, close%assign) <= CLOSE_TOL, 'distances and assignments agree within 2e-6; '//trim(label))
        call assert_true(close%shift <= SHIFT_TOL .and. close%width <= WIDTH_TOL,&
            &'refined shifts within 2e-5 pixels and widths within 3e-3; '//trim(label))
        call kill_fill_result(host)
        call kill_fill_result(one)
        call kill_fill_result(again)
        call kill_fill_result(team)
        call bench%kill
        deallocate(bench)
    end subroutine test_match_gpu

    ! A class the table leaves out is not scored on the matching device: no particle holds an entry of it and none is
    ! assigned to it, while every other class keeps its entries
    subroutine test_match_inactive_class( route )
        integer, intent(in) :: route
        integer,                     parameter           :: NP = 6, KOUT = 7
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result) :: whole, cut
        character(len=16)     :: label
        integer               :: i, nkept
        label = merge('sparse', 'dense ', route == PMB_ROUTE_2D_SPARSE)
        write(*,'(A)') 'test_match_inactive_class, '//trim(label)
        allocate(bench)
        call bench%new(NCLS_MATCH_FAST, 1, NP, 1, .true., .false., .false., 0, fills_route=route, device=PMB_DEVICE_MATCH_HOST,&
            &small=.true., planted=.true.)
        call bench%run_fill(1, NP, 1, whole, l_flow=.true.)
        call bench%run_fill(1, NP, 1, cut,   l_flow=.true., inactive=KOUT)
        nkept = 0
        do i = 1, NP
            nkept = nkept + count(cut%inpls(:,i) > 0)
        enddo
        call assert_true(any(whole%inpls(KOUT,:) > 0), 'the class has entries while the table holds it; '//trim(label))
        call assert_int(0, count(cut%inpls(KOUT,:) > 0), 'a class left out has no entry; '//trim(label))
        call assert_int(0, count(cut%assign_ref == KOUT), 'and no particle is assigned to it; '//trim(label))
        call assert_true(nkept > 0 .and. all(cut%assign_ref >= 1), 'the other classes keep their entries and every particle a class; '//trim(label))
        call kill_fill_result(whole)
        call kill_fill_result(cut)
        call bench%kill
        deallocate(bench)
    end subroutine test_match_inactive_class

    ! The poses a table takes from the matching device are the host's: the host's kernel at a refined entry's class,
    ! rotation and shift (the shift in the particle's axes, turned to the class's at the rotation) gives the entry's
    ! loss
    subroutine test_match_refined_pose( route )
        integer, intent(in) :: route
        integer,                     parameter           :: NP = 12
        class(polar_matching_bench), allocatable, target :: bench
        class(parameters),           pointer             :: p
        class(builder),              pointer             :: b
        type(pmb_fill_result) :: card
        character(len=16)     :: label
        real                  :: sh_kernel(2), dist_at, worst
        integer               :: i, icls, npose
        logical               :: l_refined
        label = merge('sparse', 'dense ', route == PMB_ROUTE_2D_SPARSE)
        write(*,'(A)') 'test_match_refined_pose, '//trim(label)
        allocate(bench)
        call bench%new(NCLS_MATCH_FAST, 1, NP, 1, .true., .false., .false., 0, fills_route=route,&
            &device=PMB_DEVICE_MATCH_HOST, small=.true., planted=.true.)
        call bench%run_fill(1, NP, 1, card, l_flow=.true.)
        call bench%get_toolbox(p, b)
        npose = 0
        worst = 0.
        do i = 1, NP
            do icls = 1, card%nrefs
                ! an entry with a shift is a refined one: the sparse harness gathers zero for the others
                if( card%inpls(icls,i) < 1 ) cycle
                if( route == PMB_ROUTE_2D_SPARSE )then
                    l_refined = any(card%shifts(:,icls,i) /= 0.)
                else
                    l_refined = all(card%shifts(:,icls,i) < huge(1.))
                endif
                if( .not. l_refined ) cycle
                sh_kernel = shift_ptcl2ref(card%shifts(:,icls,i), b%pftc%get_rot(card%inpls(icls,i)))
                call b%pftc%gen_euclid_val_at(icls, i, sh_kernel, card%inpls(icls,i), dist_at)
                npose = npose + 1
                worst = max(worst, abs(dist_at - card%dists(icls,i)) / max(1., dist_at))
            enddo
        enddo
        write(*,'(A,I0,A,ES9.2)') '    refined entries ', npose, ', largest difference from the host''s kernel at the entry''s pose ', worst
        call assert_true(npose > 0, 'the device refined pairs; '//trim(label))
        call assert_true(dble(worst) <= CLOSE_TOL, 'a refined entry''s loss is the host''s at its class, rotation and shift; '//trim(label))
        call kill_fill_result(card)
        call bench%kill
        deallocate(bench)
    end subroutine test_match_refined_pose

    ! The rows a classic stage without shifts reads its classes' scores from, through the pass from the device of
    ! kind device, for a batch whose halves are interleaved: against the host's row of the pair, the score and the
    ! host's score at the row's rotation within the bound of a least loss in nats
    subroutine test_card_rows( device, ncls, nptcls )
        use simple_eul_prob_tab_utils, only: posterior_temperature
        integer, intent(in) :: device, ncls, nptcls
        class(polar_matching_bench), allocatable, target :: bench
        class(matcher_gpu_pass),     allocatable         :: pass
        class(parameters),           pointer             :: p
        class(builder),              pointer             :: b
        real,                        allocatable         :: corrs(:)
        integer,                     allocatable         :: pinds_b(:)
        character(len=16) :: label
        real(dp)          :: worst_score, worst_rot, temp
        integer           :: i, icls, nbad
        label = merge('GPU     ', 'stand-in', device == PMB_DEVICE_MATCH_GPU)
        write(*,'(A,I0,A,I0,A)') 'test_card_rows, '//trim(label)//', ', ncls, ' classes, ', nptcls, ' particles'
        allocate(bench, pass)
        call bench%new(ncls, 1, nptcls, 1, .true., .false., .false., 0, fills_route=PMB_ROUTE_2D_DENSE, device=device,&
            &small=.true., planted=.true.)
        call bench%get_toolbox(p, b)
        pinds_b = [(i, i = 1, nptcls)]
        allocate(corrs(b%pftc%get_nrots()))
        pass%l_rows = .true.
        call pass%load_rows2D(p, b%pftc, nptcls)
        call assert_true(pass%l_rows, 'the device takes the search''s classes; '//trim(label))
        call pass%score_rows2D(b%pftc, pinds_b)
        call assert_int(nptcls, s2D%row_n, 'the batch''s rows are in the search''s state; '//trim(label))
        worst_score = 0.d0
        worst_rot   = 0.d0
        nbad        = 0
        do i = 1, nptcls
            temp = real(posterior_temperature(b%pftc%wsqsum_ptcl_now(i), b%pftc%get_pftsz()), dp)
            do icls = 1, ncls
                call b%pftc%gen_objfun_vals(icls, i, [0.,0.], corrs)
                if( s2D%row_inpls(icls,i) < 1 .or. s2D%row_inpls(icls,i) > size(corrs) .or. .not. (s2D%row_corrs(icls,i) > 0.) )then
                    nbad = nbad + 1
                    cycle
                endif
                worst_score = max(worst_score, temp * abs(log(real(maxval(corrs), dp)) - log(real(s2D%row_corrs(icls,i), dp))))
                worst_rot   = max(worst_rot,   temp * (log(real(maxval(corrs), dp)) - log(real(corrs(s2D%row_inpls(icls,i)), dp))))
            enddo
        enddo
        write(*,'(A,2(1X,ES9.2),A,I0)') '    largest differences in nats (the score from the host''s best, the host''s score at the row''s&
            & rotation from its best):', worst_score, worst_rot, '; pairs without a row ', nbad
        call assert_int(0, nbad, 'every pair has a row; '//trim(label))
        call assert_true(worst_score <= ROW_TOL_NATS, 'a class''s score from the device is the host''s best over the rotations; '//trim(label))
        call assert_true(worst_rot <= ROW_TOL_NATS, 'and its rotation has the host''s best score; '//trim(label))
        call pass%kill
        call clean_strategy2D
        call bench%kill
        deallocate(bench, pass, corrs, pinds_b)
    end subroutine test_card_rows

    ! The passes the card searches whole: greedy with shifts under the polar shift map, from the third iteration on, which
    ! is the first to search shifts, and not in the stream's pool
    subroutine test_poses_form()
        class(parameters), allocatable :: p
        write(*,'(A)') 'test_poses_form'
        allocate(p)
        p%refine     = 'greedy'
        p%stream2d   = 'no'
        p%cc_objfun  = OBJFUN_EUCLID
        p%l_doshift  = .true.
        p%l_centring = .true.
        call assert_true(poses2D_form(p, 3), 'a greedy pass with shifts under the shift map is searched on the card')
        call assert_true(.not. poses2D_form(p, 2), 'an iteration that searches no shift is not')
        p%l_centring = .false.
        call assert_true(.not. poses2D_form(p, 3), 'nor one without the shift map')
        p%l_centring = .true.
        p%cc_objfun  = OBJFUN_CC
        call assert_true(.not. poses2D_form(p, 3), 'nor one of objfun=cc')
        p%cc_objfun  = OBJFUN_EUCLID
        p%stream2d   = 'yes'
        call assert_true(.not. poses2D_form(p, 3), 'nor the stream''s pool')
        p%stream2d   = 'no'
        p%refine     = 'snhc_smpl'
        call assert_true(.not. poses2D_form(p, 3), 'nor another classic mode')
        deallocate(p)
    end subroutine test_poses_form

    ! The greedy search on the card: a batch's poses through the pass from the device of kind device and their commit by
    ! the strategy, over planted particles, the planted classes of the first two emptied. Every pose is of a populated
    ! class and scored as the host scores that pose, no worse than the host's best at the stored shift; the strategy
    ! writes the pose, its shift about the stored one, also one no search would give
    subroutine test_card_poses( device, ncls, nptcls )
        use simple_eul_prob_tab_utils, only: posterior_temperature
        integer, intent(in) :: device, ncls, nptcls
        integer,                     parameter           :: LAST_ITER = 31, FORCED_INPL = 5, PLACE = 17
        real,                        parameter           :: STORED_SHIFT(2) = [1.25, -0.75], FORCED_SHIFT(2) = [0.5, -1.], FORCED_CORR = 0.25
        class(polar_matching_bench), allocatable, target :: bench
        class(matcher_gpu_pass),     allocatable         :: pass
        class(strategy2D_greedy),    allocatable         :: greedy
        class(parameters),           pointer             :: p
        class(builder),              pointer             :: b
        class(oris),                 pointer             :: os
        real,                        allocatable         :: corrs(:)
        integer,                     allocatable         :: pinds_b(:)
        type(strategy2D_spec) :: spec
        character(len=16)     :: label
        real(dp)              :: worst_score, worst_stored, temp, best_stored
        real                  :: sh(2), worst_commit
        integer               :: i, icls, iout(2), iforced, itrue, ihost, nempty, ntrue(2), nwidth, nother
        label = merge('GPU     ', 'stand-in', device == PMB_DEVICE_MATCH_GPU)
        write(*,'(A,I0,A,I0,A)') 'test_card_poses, '//trim(label)//', ', ncls, ' classes, ', nptcls, ' particles'
        allocate(bench, pass)
        call bench%new(ncls, 1, nptcls, 1, .true., .false., .false., 0, fills_route=PMB_ROUTE_2D_DENSE, device=device,&
            &small=.true., planted=.true.)
        call bench%get_toolbox(p, b)
        os           => b%spproj%os_ptcl2D
        p%refine     = 'greedy'
        p%which_iter = LAST_ITER
        p%startit    = LAST_ITER
        pinds_b      = [(i, i = 1, nptcls)]
        allocate(corrs(b%pftc%get_nrots()))
        ! the planted class of particle i, as the harness plants it; those of the first two hold no particle
        iout = [1 + mod(7, ncls), 1 + mod(14, ncls)]
        icls = 1
        do while( any(iout == icls) )
            icls = icls + 1
        enddo
        iforced = icls
        do i = 1, nptcls
            call os%set(i, 'class', real(iforced))
            call os%set_shift(i, STORED_SHIFT)
        enddo
        call prep_strategy2D_glob(p, b%spproj, b%pftc%get_nrots(), 0.)
        s2D%cls_pops       = 5
        s2D%cls_pops(iout) = 0
        call prep_strategy2D_batch(p, b%spproj, LAST_ITER, nptcls, pinds_b)
        pass%l_rows  = .true.
        pass%l_poses = .true.
        call pass%load_poses2D(p, b%pftc, nptcls)
        call assert_true(pass%l_poses, 'the device takes the classes of the search; '//trim(label))
        call pass%score_poses2D(p, b%pftc, os, pinds_b, PLACE)
        worst_score  = 0.d0
        worst_stored = 0.d0
        nempty       = 0
        ntrue        = 0
        do i = 1, nptcls
            temp = real(posterior_temperature(b%pftc%wsqsum_ptcl_now(i), b%pftc%get_pftsz()), dp)
            if( s2D%cls_pops(s3D%pose_refs(i)) < 1 ) nempty = nempty + 1
            itrue = 1 + mod(7 * i, ncls)
            best_stored = 0.d0
            ihost       = 0
            do icls = 1, ncls
                if( s2D%cls_pops(icls) < 1 ) cycle
                call b%pftc%gen_objfun_vals(icls, i, [0.,0.], corrs)
                if( real(maxval(corrs), dp) <= best_stored ) cycle
                best_stored = real(maxval(corrs), dp)
                ihost       = icls
            enddo
            if( ihost            == itrue ) ntrue(1) = ntrue(1) + 1
            if( s3D%pose_refs(i) == itrue ) ntrue(2) = ntrue(2) + 1
            sh = shift_ptcl2ref(s3D%pose_shs(:,i), b%pftc%get_rot(s3D%pose_inpls(i)))
            call b%pftc%gen_objfun_vals(s3D%pose_refs(i), i, sh, corrs)
            worst_score  = max(worst_score,  temp * abs(log(real(s3D%pose_corrs(i), dp)) - log(real(corrs(s3D%pose_inpls(i)), dp))))
            worst_stored = max(worst_stored, temp * (log(best_stored) - log(real(s3D%pose_corrs(i), dp))))
        enddo
        write(*,'(A,2(1X,ES9.2),2(A,I0))') '    largest differences in nats (the score from the host''s at the pose, the host''s best at&
            & the stored shift from the score):', worst_score, worst_stored, '; the planted class: host ', ntrue(1), ', device ', ntrue(2)
        call assert_int(0, nempty, 'no particle takes a class that holds none; '//trim(label))
        call assert_true(worst_score <= ROW_TOL_NATS, 'a pose''s score is the host''s at that pose; '//trim(label))
        call assert_true(worst_stored <= ROW_TOL_NATS, 'no pose is worse than the host''s best at the stored shift; '//trim(label))
        call assert_true(ntrue(1) > 0 .and. ntrue(2) >= ntrue(1), 'the planted class is found no less often than by the host at the&
            & stored shift; '//trim(label))
        call assert_true(any(s2D%pose_widths(1:nptcls) >= 0.), 'the search refined a shift; '//trim(label))
        ! the last particle's pose is none a search would give
        s3D%pose_refs(nptcls)    = iforced
        s3D%pose_inpls(nptcls)   = FORCED_INPL
        s3D%pose_corrs(nptcls)   = FORCED_CORR
        s3D%pose_shs(:,nptcls)   = FORCED_SHIFT
        s2D%pose_widths(nptcls)  = -1.
        worst_commit = 0.
        nwidth       = 0
        nother       = 0
        do i = 1, nptcls
            spec%iptcl       = i
            spec%iptcl_batch = i
            spec%iptcl_map   = PLACE + i - 1
            call os%set(i, 'shsig', -1.)
            allocate(greedy)
            call greedy%new(p, spec, b)
            call greedy%srch(os)
            if( nint(os%get(i, 'class')) /= s3D%pose_refs(i) .or. nint(os%get(i, 'inpl')) /= s3D%pose_inpls(i) ) nother = nother + 1
            if( (os%get(i, 'shsig') >= 0.) .neqv. (s2D%pose_widths(i) >= 0.) ) nwidth = nwidth + 1
            worst_commit = max(worst_commit, maxval(abs(os%get_2Dshift(i) - STORED_SHIFT - s3D%pose_shs(:,i))),&
                &maxval(abs(greedy%s%best_shvec - s3D%pose_shs(:,i))), abs(os%get(i, 'corr') - s3D%pose_corrs(i)))
            call greedy%kill
            deallocate(greedy)
        enddo
        call assert_int(0, nother, 'the strategy writes the card''s class and rotation; '//trim(label))
        call assert_true(worst_commit <= 1.e-5, 'and its score and its shift about the stored one; '//trim(label))
        call assert_int(0, nwidth, 'a refined shift centres the particle, a stored one does not; '//trim(label))
        call pass%kill
        call clean_strategy2D
        call clean_strategy3D
        nullify(os)
        call bench%kill
        deallocate(bench, pass, corrs, pinds_b)
    end subroutine test_card_poses

    ! the dense posterior draw on a synthetic table of 150 particles and 20 classes with ties (a flat particle,
    ! identical particles, a class tie at the minimum, invalid distances): at a huge temperature every particle with a unique finite minimum takes its
    ! argmin (its distance and in-plane index), a class tie one of the tied classes, the flat particle any class;
    ! the invalid one is not assigned (its row says nothing about its class) and stays out of the assigned and
    ! class-mode counts; a particle without a temperature takes its argmin too; at T = 2 on distances
    ! in [0, 4] some particles leave the mode; the same seed gives the same assignment and another seed another
    subroutine test_dense_posterior_assignment()
        integer, parameter   :: NP = 150, NC = 20
        real,    allocatable :: dists(:,:)
        integer, allocatable :: pinds_t(:), icls_a(:), icls_b(:)
        type(eul_prob_tab2D)              :: tab
        integer                           :: i, icls, nwrong, loc(1), ncls_prev, npeaks_prev, nmode
        logical                           :: l_unique(NP)
        character(len=len(params%refine)) :: refine_prev
        write(*,'(A)') 'test_dense_posterior_assignment'
        ncls_prev   = params%ncls
        npeaks_prev = params%npeaks_inpl
        refine_prev = params%refine
        params%ncls        = NC
        params%npeaks_inpl = NC
        params%refine      = 'prob'
        pinds_t = [(i, i=1,NP)]
        allocate(dists(NC,NP))
        call seed_rnd_fixed(20261023)
        do i = 1, NP
            do icls = 1, NC
                dists(icls,i) = 4. * ran3()
            enddo
        enddo
        dists(:,1)  = 1.5 ! flat
        dists(:,8)  = dists(:,7) ! identical particles
        dists(:,9)  = max(dists(:,9), 0.5) ! the tie below is the only minimum, whatever the random fill drew
        dists(3,9)  = 0.01 ! a class tie at the minimum
        dists(11,9) = 0.01
        dists(5,12) = huge(1.) ! invalid distances
        dists(:,13) = huge(1.)
        l_unique = .true.
        l_unique([1,9,13]) = .false.
        ! a huge temperature: the argmin
        call set_fixed_seed(5001, propagate=.true.)
        call assign_dense(tab, 1.e9)
        nwrong = 0
        do i = 1, NP
            if( l_unique(i) )then
                loc = minloc(dists(:,i))
                if( tab%assgn_map(i)%icls /= loc(1) ) nwrong = nwrong + 1
                if( tab%assgn_map(i)%dist /= dists(loc(1),i) ) nwrong = nwrong + 1
                if( tab%assgn_map(i)%inpl /= loc(1) ) nwrong = nwrong + 1
            endif
        enddo
        call assert_int(0, nwrong, 'a huge temperature gives every particle with a unique minimum its argmin class')
        call assert_true(tab%assgn_map(9)%icls == 3 .or. tab%assgn_map(9)%icls == 11, 'a class tie draws one of the tied classes')
        call assert_true(tab%assgn_map(1)%icls >= 1 .and. tab%assgn_map(1)%icls <= NC, 'the flat particle takes a class')
        call assert_true(tab%assgn_map(13)%icls == 0 .and. tab%assgn_map(13)%inpl == 0 .and. &
            &tab%assgn_map(13)%dist == huge(1.) .and. tab%assgn_map(13)%x == 0. .and. tab%assgn_map(13)%y == 0. .and. &
            &.not. tab%assgn_map(13)%has_sh, 'the particle without a valid distance is not assigned')
        call assert_int(NP - 1, tab%nassigned, 'the particle without a valid distance is not counted as assigned')
        nmode = 0
        do i = 1, NP
            if( i == 13 ) cycle
            loc = minloc(dists(:,i))
            if( tab%assgn_map(i)%icls == loc(1) ) nmode = nmode + 1
        enddo
        call assert_int(nmode, tab%nmode, 'the class-mode count leaves the particle without a valid distance out')
        call assert_true(all(tab%assgn_map(:)%frac == 100.) .and. all(tab%assgn_map(:)%npeaks == 0), 'frac 100 and no peak count')
        icls_a = tab%assgn_map(:)%icls
        ! no temperature from the fill: the argmin, as at the huge temperature
        call set_fixed_seed(5001, propagate=.true.)
        call assign_dense(tab, 0.)
        call assert_int(0, count(pack(tab%assgn_map(:)%icls, l_unique) /= pack(icls_a, l_unique)),&
            &'a particle without a temperature takes its argmin')
        ! T = 2: some particles leave the mode, at the same seed the same ones
        call set_fixed_seed(5002, propagate=.true.)
        call assign_dense(tab, 2.)
        icls_a = tab%assgn_map(:)%icls
        nwrong = 0
        do i = 1, NP
            if( .not. l_unique(i) ) cycle
            loc = minloc(dists(:,i))
            if( icls_a(i) /= loc(1) ) nwrong = nwrong + 1
            if( tab%assgn_map(i)%dist /= dists(icls_a(i),i) ) nwrong = nwrong + NP
        enddo
        call assert_true(nwrong > 0 .and. nwrong < NP, 'at T = 2 some particles leave the mode, with the drawn class''s distance')
        call set_fixed_seed(5002, propagate=.true.)
        call assign_dense(tab, 2.)
        call assert_int(0, count(tab%assgn_map(:)%icls /= icls_a), 'the same seed gives the same dense posterior assignment')
        call set_fixed_seed(5003, propagate=.true.)
        call assign_dense(tab, 2.)
        icls_b = tab%assgn_map(:)%icls
        call assert_true(any(icls_b /= icls_a), 'another seed gives another dense posterior assignment')
        call tab%kill
        params%ncls        = ncls_prev
        params%npeaks_inpl = npeaks_prev
        params%refine      = refine_prev

    contains

        ! the pipeline's table over the particles, every row's candidates (one per class, the in-plane index the
        ! class) appended to the first thread buffer as the fill appends them, the temperature set, the batch of
        ! every row assigned
        subroutine assign_dense( t, temp )
            type(eul_prob_tab2D), intent(inout) :: t
            real,                 intent(in)    :: temp
            type(prob_candidate) :: candidate
            integer              :: ip, ic
            call t%new_pipeline(params, build, pinds_t)
            do ip = 1, NP
                do ic = 1, NC
                    candidate      = prob_candidate()
                    candidate%iref = ic
                    candidate%inpl = ic
                    candidate%dist = dists(ic,ip)
                    call t%candidate_buffers(1)%append(ip, candidate)
                enddo
            enddo
            t%temps = temp
            call t%open_assignment
            call t%assign_batch(1, NP)
            call t%close_assignment
        end subroutine assign_dense

    end subroutine test_dense_posterior_assignment

    ! the sparse posterior draw on a synthetic candidate batch of 300 particles and 20 classes (1 to 20 candidates
    ! per particle, ties, candidates without an in-plane index): at a huge temperature every particle takes a
    ! candidate at its smallest valid distance, with the peak count of the candidates with an in-plane index and
    ! their fraction of the classes; at T = 2 some particles leave the mode; the same seed gives the same
    ! assignment and another seed another
    subroutine test_sparse_posterior_assignment()
        integer,               parameter   :: NP = 300, NC = 20
        class(eul_prob_tab2D), allocatable :: tab
        type(prob_candidate),  allocatable :: cands(:)
        integer,               allocatable :: counts(:), pinds_t(:), icls_a(:), icls_b(:)
        integer                           :: i, k, n, nwrong, npeaks, ncls_prev, npeaks_prev
        real                              :: best
        character(len=len(params%refine)) :: refine_prev
        write(*,'(A)') 'test_sparse_posterior_assignment'
        ncls_prev   = params%ncls
        npeaks_prev = params%npeaks_inpl
        refine_prev = params%refine
        params%ncls        = NC
        params%npeaks_inpl = NC
        params%refine      = 'prob_neigh'
        pinds_t = [(i, i=1,NP)]
        call seed_rnd_fixed(20261023)
        allocate(counts(NP))
        do i = 1, NP
            counts(i) = 1 + int(ran3() * real(NC-1))
        enddo
        counts(7:8) = NC
        allocate(cands(sum(counts)))
        n = 0
        do i = 1, NP
            do k = 1, counts(i)
                n = n + 1
                cands(n)%iref = 1 + mod(k * 7 + i, NC)
                cands(n)%inpl = 1 + int(ran3() * 35.)
                cands(n)%dist = 4. * ran3()
                if( k > 1 .and. ran3() < 0.05 ) cands(n)%inpl = 0 ! not a candidate
            enddo
        enddo
        n = sum(counts(1:6))
        cands(n+1:n+NC)%dist = 0.7 ! a flat particle
        cands(n+1:n+NC)%inpl = 3
        allocate(tab)
        ! a huge temperature: a candidate at the smallest valid distance
        call set_fixed_seed(6001, propagate=.true.)
        call assign_sparse(tab, 1.e9)
        nwrong = 0
        n = 0
        do i = 1, NP
            best   = huge(1.)
            npeaks = 0
            do k = 1, counts(i)
                if( cands(n+k)%inpl > 0 )then
                    npeaks = npeaks + 1
                    best   = min(best, cands(n+k)%dist)
                endif
            enddo
            if( tab%assgn_map(i)%dist /= best ) nwrong = nwrong + 1
            if( tab%assgn_map(i)%npeaks /= npeaks ) nwrong = nwrong + 1
            if( abs(tab%assgn_map(i)%frac - 100. * real(npeaks) / real(NC)) > 1.e-4 ) nwrong = nwrong + 1
            if( tab%assgn_map(i)%inpl < 1 ) nwrong = nwrong + 1
            n = n + counts(i)
        enddo
        call assert_int(0, nwrong, 'a huge temperature gives every particle a candidate at its smallest valid distance')
        call tab%kill
        ! T = 2: some particles leave the mode, at the same seed the same ones
        call set_fixed_seed(6002, propagate=.true.)
        call assign_sparse(tab, 2.)
        icls_a = tab%assgn_map(:)%icls
        nwrong = 0
        n = 0
        do i = 1, NP
            best = huge(1.)
            do k = 1, counts(i)
                if( cands(n+k)%inpl > 0 ) best = min(best, cands(n+k)%dist)
            enddo
            if( tab%assgn_map(i)%dist > best ) nwrong = nwrong + 1
            n = n + counts(i)
        enddo
        call assert_true(nwrong > 0 .and. nwrong < NP, 'at T = 2 some particles leave the mode')
        call tab%kill
        call set_fixed_seed(6002, propagate=.true.)
        call assign_sparse(tab, 2.)
        call assert_int(0, count(tab%assgn_map(:)%icls /= icls_a), 'the same seed gives the same sparse posterior assignment')
        call tab%kill
        call set_fixed_seed(6003, propagate=.true.)
        call assign_sparse(tab, 2.)
        icls_b = tab%assgn_map(:)%icls
        call assert_true(any(icls_b /= icls_a), 'another seed gives another sparse posterior assignment')
        call tab%kill
        deallocate(tab)
        params%ncls        = ncls_prev
        params%npeaks_inpl = npeaks_prev
        params%refine      = refine_prev

    contains

        ! the pipeline's table over the particles, every particle's candidates appended to the first thread
        ! buffer in their order (the order the fill gives the batch's store), the temperature set, the batch of
        ! every row assigned
        subroutine assign_sparse( t, temp )
            class(eul_prob_tab2D), intent(inout) :: t
            real,                  intent(in)    :: temp
            integer :: ip, k, pos
            call t%new_pipeline(params, build, pinds_t)
            pos = 0
            do ip = 1, NP
                do k = 1, counts(ip)
                    pos = pos + 1
                    call t%candidate_buffers(1)%append(ip, cands(pos))
                enddo
            enddo
            t%temps = temp
            call t%open_assignment
            call t%assign_batch(1, NP)
            call t%close_assignment
        end subroutine assign_sparse

    end subroutine test_sparse_posterior_assignment

    ! refine=prob: every particle carries a candidate per class; at the sharp temperature the draw is the smaller
    ! distance, and a refined candidate keeps its shift through the batch's rows
    subroutine test_dense_batch()
        type(prob_candidate) :: candidates(6)
        integer              :: particle_indices(6)
        write(*,'(A)') 'test_dense_batch'
        params%refine = 'prob'
        call set_candidate(candidates(1),1,0.1)
        call set_candidate(candidates(2),2,0.9)
        call set_candidate(candidates(3),1,0.8)
        call set_candidate(candidates(4),2,0.2)
        call set_candidate(candidates(5),1,0.3)
        call set_candidate(candidates(6),2,0.4)
        candidates(4)%x      =  1.5
        candidates(4)%y      = -2.5
        candidates(4)%has_sh = .true.
        particle_indices = [1,1,2,2,3,3]
        call assign_batch_of(particle_indices, candidates)
        call assert_assignment('dense batch',[1,2,1],[0.1,0.2,0.3],[0,0,0],[100.,100.,100.])
        call assert_shifts('dense batch',[0.,1.5,0.],[0.,-2.5,0.],[.false.,.true.,.false.])
        call table%kill
    end subroutine test_dense_batch

    ! refine=prob_neigh: the batch carries only the evaluated candidates, one or two per particle
    subroutine test_sparse_batch()
        type(prob_candidate) :: candidates(4)
        integer              :: particle_indices(4)
        write(*,'(A)') 'test_sparse_batch'
        params%refine = 'prob_neigh'
        call set_candidate(candidates(1),1,0.1)
        call set_candidate(candidates(2),2,0.2)
        call set_candidate(candidates(3),1,0.3)
        call set_candidate(candidates(4),2,0.4)
        particle_indices = [1,2,3,3]
        call assign_batch_of(particle_indices, candidates)
        call assert_assignment('sparse batch',[1,2,1],[0.1,0.2,0.3],[1,1,2],[50.,50.,100.])
        call table%kill
    end subroutine test_sparse_batch

    ! Uneven batches preserve global IDs, seed/refined shifts and untouched rows outside the current batch.
    subroutine test_sparse_uneven_batches()
        integer,               parameter   :: NP = 11, BS = 4
        class(eul_prob_tab2D), allocatable :: tab
        type(prob_candidate) :: candidate
        integer              :: ids(NP), i, first, last, best_class
        real                 :: expected_x, expected_y
        write(*,'(A)') 'test_sparse_uneven_batches'
        allocate(tab)
        params%refine    = 'prob_neigh'
        params%l_doshift = .true.
        ids = [(100 + 7*i, i=1,NP)]
        call tab%new_pipeline(params, build, ids)
        tab%temps = 1.e9
        do i = 1,NP
            tab%seed_shifts(:,i) = [real(i), -real(i)]
            tab%seed_has_sh(i) = .true.
        enddo
        call tab%open_assignment
        do first = 1,NP,BS
            last = min(NP, first + BS - 1)
            do i = first,last
                best_class = 1 + mod(i, NCLASSES)
                candidate = prob_candidate()
                candidate%iref = best_class
                candidate%inpl = best_class
                candidate%dist = 0.1
                if( mod(i,2) == 0 )then
                    candidate%has_sh = .true.
                    candidate%x = 0.5 * real(i)
                    candidate%y = 0.25 * real(i)
                endif
                call tab%candidate_buffers(1)%append(i, candidate)
                candidate = prob_candidate()
                candidate%iref = 3 - best_class
                candidate%inpl = 3 - best_class
                candidate%dist = 0.9
                call tab%candidate_buffers(1)%append(i, candidate)
            enddo
            call tab%assign_batch(first, last)
            if( last < NP ) call assert_true(all(tab%assgn_map(last+1:)%icls == 0), 'sparse batch leaves later rows untouched')
        enddo
        call tab%close_assignment
        do i = 1,NP
            call assert_int(ids(i), tab%assgn_map(i)%pind, 'uneven sparse batches preserve global particle IDs')
            call assert_int(1 + mod(i,NCLASSES), tab%assgn_map(i)%icls, 'uneven sparse batches draw the unique minimum')
            call assert_int(2, tab%assgn_map(i)%npeaks, 'uneven sparse batches preserve candidate counts')
            expected_x = real(i)
            expected_y = -real(i)
            if( mod(i,2) == 0 )then
                expected_x = 0.5 * real(i)
                expected_y = 0.25 * real(i)
            endif
            call assert_true(tab%assgn_map(i)%has_sh, 'uneven sparse batches retain seeded and refined shifts')
            call assert_true(tab%assgn_map(i)%x == expected_x .and. tab%assgn_map(i)%y == expected_y, &
                &'uneven sparse batches map shifts to the right particle')
        enddo
        call tab%kill
        deallocate(tab)
        params%l_doshift = .false.
    end subroutine test_sparse_uneven_batches

    ! two particles share their best class: at the sharp temperature both draw it, no class forced to be populated
    subroutine test_sparse_shared_best_class()
        type(prob_candidate) :: candidates(6)
        integer              :: particle_indices(6)
        write(*,'(A)') 'test_sparse_shared_best_class'
        params%refine = 'prob_neigh'
        call set_candidate(candidates(1),1,0.5)
        call set_candidate(candidates(2),2,0.1)
        call set_candidate(candidates(3),1,0.4)
        call set_candidate(candidates(4),2,0.2)
        call set_candidate(candidates(5),1,0.3)
        call set_candidate(candidates(6),2,0.6)
        particle_indices = [1,1,2,2,3,3]
        call assign_batch_of(particle_indices, candidates)
        call assert_assignment('sparse shared best class',[2,2,1],[0.1,0.2,0.3],[2,2,2],[100.,100.,100.])
        call table%kill
    end subroutine test_sparse_shared_best_class

    ! refine=prob_neigh: a particle whose candidates have no finite distance is not assigned (no class, in-plane
    ! index or shift) and stays out of the assigned and class-mode counts; the others draw their best class
    subroutine test_sparse_invalid_row()
        type(prob_candidate) :: candidates(6)
        integer              :: particle_indices(6)
        write(*,'(A)') 'test_sparse_invalid_row'
        params%refine = 'prob_neigh'
        call set_candidate(candidates(1),1,0.1)
        call set_candidate(candidates(2),2,0.5)
        call set_candidate(candidates(3),1,huge(1.))
        call set_candidate(candidates(4),2,huge(1.))
        call set_candidate(candidates(5),1,0.6)
        call set_candidate(candidates(6),2,0.3)
        particle_indices = [1,1,2,2,3,3]
        call assign_batch_of(particle_indices, candidates)
        call assert_true(all(table%assgn_map(:)%icls == [1,0,2]), 'sparse invalid row: the valid particles draw their best class, the invalid one none')
        call assert_true(table%assgn_map(2)%inpl == 0 .and. table%assgn_map(2)%dist == huge(1.) .and. &
            &table%assgn_map(2)%x == 0. .and. table%assgn_map(2)%y == 0. .and. .not. table%assgn_map(2)%has_sh, &
            &'sparse invalid row: no in-plane index, distance or shift')
        call assert_int(2, table%nassigned, 'sparse invalid row: two particles assigned')
        call assert_int(2, table%nmode,     'sparse invalid row: the class-mode count is the valid particles''')
        call table%kill
    end subroutine test_sparse_invalid_row

    ! The in-plane quadrature of one row's posterior (the 2D insertion's selector) against closed forms, on rows of
    ! n = 360 rotations at temperature 1: a flat row gives K points at the cumulative ranks (j - 1 + v) / K, so with
    ! K = 8 and v = 0.3 the rotations 14 + 45 (j - 1), weights 1/8, and an angular response that vanishes on every
    ! harmonic but the multiples of 8 (the rule averages over a cyclic group of order K, not the circle: the harmonics
    ! 8 and 16 survive at full amplitude); a row with all its mass in one rotation gives that rotation at weight 1, at
    ! a huge temperature too; two equal rotations split the points; a row across the cut of the index (rotations 359,
    ! 360, 1, 2) keeps its circular mean; masses 4/7, 2/7, 1/7 in three rotations are recovered exactly by K = 7 at v =
    ! 0.5 (the points fall at the cumulative ranks 1/14 .. 13/14) with every harmonic equal to the full row's; a row
    ! without a valid distance gives no entry and one valid distance that one. A Gaussian row of 10 rotations' width
    ! (n_eff 41.3): at K = 64 the response on the harmonics up to 8 is within 0.02 of the full row's at two phases
    ! (an emulation of the rule in Python, with the same row, gave a largest difference of 0.0134); K = 32 on a flat
    ! row leaves the multiples of 32 at 0.988 and every other harmonic up to 20 below 0.05 (emulation: 0.035). The
    ! points are snapped to the rotation grid, so the cancellation is exact only where K divides n (K = 36 at the
    ! phase 0.37: rotations 4 + 10 (j - 1), every harmonic up to 50 but the multiples of 36 below 1e-5) and
    ! otherwise leaves a residual that grows with the harmonic: K = 64 keeps 12.5 % of harmonic 40 at any phase
    ! (emulation: 0.1250 at the phases 0.3 and 0.7), and no harmonic up to 50 above that
    subroutine test_inpl_quadrature()
        integer, parameter :: N            = 360, KMAX = 64
        real,    parameter :: TOL_HARMONIC = 1.e-5, TOL_GAUSS = 0.02, TOL_QUANT = 0.05
        real     :: dists(N), w(KMAX), neff, full(N)
        integer  :: inds(KMAX), nent, m, j, k
        real(dp) :: hq, hf
        logical  :: l_ok
        write(*,'(A)') 'test_inpl_quadrature'
        ! a flat row, K = 8 at v = 0.3
        dists = 1.
        call inpl_quadrature(N, dists, 1., 8, 0.3_dp, nent, inds, w, neff)
        call assert_int(8, nent, 'a flat row gives K entries')
        l_ok = .true.
        do j = 1,nent
            if( inds(j) /= 14 + 45*(j-1) ) l_ok = .false.
            if( abs(w(j) - 0.125) > 1.e-7 ) l_ok = .false.
        enddo
        call assert_true(l_ok, 'a flat row at K = 8, v = 0.3 gives the rotations 14 + 45 (j - 1) at weight 1/8')
        call assert_real(1., sum(w(1:nent)), 1.e-6, 'the weights of the entries sum to one')
        call assert_real(360., neff, 1.e-2, 'the effective number of rotations of a flat row is its length')
        l_ok = .true.
        do m = 1,20
            hq = abs(harmonic(m, N, nent, inds, w))
            if( mod(m,8) /= 0 )then
                if( hq > TOL_HARMONIC ) l_ok = .false.
            else
                if( abs(hq - 1.d0) > TOL_HARMONIC ) l_ok = .false.
            endif
        enddo
        call assert_true(l_ok, 'a flat row at K = 8 annihilates every harmonic but the multiples of 8 (they survive at full amplitude)')
        ! a flat row, K = 32 at v = 0.7 (the points quantised to the rotation grid)
        call inpl_quadrature(N, dists, 1., 32, 0.7_dp, nent, inds, w, neff)
        l_ok = .true.
        do m = 1,20
            if( abs(harmonic(m, N, nent, inds, w)) > TOL_QUANT ) l_ok = .false.
        enddo
        call assert_true(l_ok, 'a flat row at K = 32 leaves no harmonic up to 20 above the quantisation of the points')
        call assert_real(0.988, real(abs(harmonic(32, N, nent, inds, w))), 5.e-3, 'a flat row at K = 32 leaves harmonic 32 at 0.988')
        ! K dividing n at a phase that is no tie: exactly equally spaced
        dists = 1.
        call inpl_quadrature(N, dists, 1., 36, 0.37_dp, nent, inds, w, neff)
        l_ok = nent == 36
        do j = 1,nent
            if( inds(j) /= 4 + 10*(j-1) ) l_ok = .false.
        enddo
        call assert_true(l_ok, 'a flat row at K = 36 (dividing 360) at a phase that is no tie gives the rotations 4 + 10 (j - 1)')
        l_ok = .true.
        do m = 1,50
            if( mod(m,36) /= 0 .and. abs(harmonic(m, N, nent, inds, w)) > TOL_HARMONIC ) l_ok = .false.
        enddo
        call assert_true(l_ok, 'a flat row at K = 36 annihilates every harmonic up to 50 but the multiples of 36')
        ! K = 64 does not divide n: the snapping of the points to the rotation grid leaves 12.5 % of harmonic 40
        call inpl_quadrature(N, dists, 1., 64, 0.7_dp, nent, inds, w, neff)
        call assert_real(0.125, real(abs(harmonic(40, N, nent, inds, w))), 2.e-3, &
            &'a flat row at K = 64 keeps 12.5 percent of harmonic 40: the points are snapped to the rotation grid')
        l_ok = .true.
        do m = 1,50
            if( mod(m,64) /= 0 .and. abs(harmonic(m, N, nent, inds, w)) > 0.13 ) l_ok = .false.
        enddo
        call assert_true(l_ok, 'a flat row at K = 64 leaves no harmonic up to 50 above 13 percent')
        ! all the mass in one rotation: at the temperature 1 and at the argmin temperature
        dists = 50.
        dists(37) = 0.
        call inpl_quadrature(N, dists, 1., 8, 0.3_dp, nent, inds, w, neff)
        call assert_true(nent == 1 .and. inds(1) == 37 .and. abs(w(1) - 1.) < 1.e-6, 'a row with all its mass in one rotation gives it at weight 1')
        call inpl_quadrature(N, dists, temperature_or_argmin(0.), 8, 0.3_dp, nent, inds, w, neff)
        call assert_true(nent == 1 .and. inds(1) == 37 .and. abs(w(1) - 1.) < 1.e-6, 'a huge temperature gives the argmin at weight 1')
        ! two equal rotations
        dists = 100.
        dists(10)  = 0.
        dists(100) = 0.
        call inpl_quadrature(N, dists, 1., 4, 0.5_dp, nent, inds, w, neff)
        call assert_true(nent == 2 .and. inds(1) == 10 .and. inds(2) == 100 .and. abs(w(1) - 0.5) < 1.e-6 .and. abs(w(2) - 0.5) < 1.e-6, &
            &'two equal rotations split the points evenly, merged into two entries')
        ! a row across the cut of the index
        dists = 100.
        dists([359,360,1,2]) = 0.
        call inpl_quadrature(N, dists, 1., 4, 0.5_dp, nent, inds, w, neff)
        call assert_true(nent == 4 .and. all(inds(1:4) == [1,2,359,360]), 'a row across the cut of the index gives its four rotations')
        full = 0.
        full([359,360,1,2]) = 0.25
        hq = abs(harmonic(1, N, nent, inds, w) - harmonic_row(1, N, full))
        call assert_real(0., real(hq), TOL_HARMONIC, 'a row across the cut keeps its circular mean (harmonic 1 equals the full row)')
        ! masses 4/7, 2/7, 1/7: recovered exactly by K = 7 at v = 0.5
        dists = 100.
        dists(100) = 0.
        dists(101) = log(2.)
        dists(102) = 2. * log(2.)
        call inpl_quadrature(N, dists, 1., 7, 0.5_dp, nent, inds, w, neff)
        call assert_true(nent == 3 .and. all(inds(1:3) == [100,101,102]), 'masses 4/7, 2/7, 1/7 give three entries')
        call assert_true(abs(w(1) - 4./7.) < 1.e-6 .and. abs(w(2) - 2./7.) < 1.e-6 .and. abs(w(3) - 1./7.) < 1.e-6, &
            &'masses 4/7, 2/7, 1/7 are recovered exactly at K = 7')
        call assert_real(2.60049, neff, 1.e-3, 'the effective number of rotations is exp of the entropy (4/7, 2/7, 1/7)')
        full = 0.
        full(100) = 4./7.
        full(101) = 2./7.
        full(102) = 1./7.
        l_ok = .true.
        do m = 1,20
            if( abs(harmonic(m, N, nent, inds, w) - harmonic_row(m, N, full)) > TOL_HARMONIC ) l_ok = .false.
        enddo
        call assert_true(l_ok, 'a row of masses 4/7, 2/7, 1/7 has every harmonic up to 20 equal to the full row''s')
        ! invalid and partly invalid rows
        dists = huge(1.)
        call inpl_quadrature(N, dists, 1., 8, 0.3_dp, nent, inds, w, neff)
        call assert_int(0, nent, 'a row without a valid distance gives no entry')
        dists(21) = 3.
        call inpl_quadrature(N, dists, 1., 8, 0.3_dp, nent, inds, w, neff)
        call assert_true(nent == 1 .and. inds(1) == 21 .and. abs(w(1) - 1.) < 1.e-6, 'a row with one valid distance gives that rotation at weight 1')
        ! a Gaussian row of width 10 rotations, K = 64 at two phases
        do k = 1,N
            j = min(abs(k - 100), N - abs(k - 100))
            dists(k) = 0.5 * (real(j) / 10.)**2
        enddo
        call posterior_of(N, dists, 1., full)
        do j = 1,2
            call inpl_quadrature(N, dists, 1., 64, merge(0.3_dp, 0.9_dp, j == 1), nent, inds, w, neff)
            l_ok = .true.
            do m = 1,8
                if( abs(harmonic(m, N, nent, inds, w) - harmonic_row(m, N, full)) > TOL_GAUSS ) l_ok = .false.
            enddo
            call assert_true(l_ok, 'a Gaussian row at K = 64 has its harmonics up to 8 within the emulated error of the full row''s')
        enddo
        call assert_real(41.327, neff, 1.e-2, 'the effective number of rotations of the Gaussian row')
        hf = sum(real(full,dp))
        call assert_real(1., real(hf), 1.e-5, 'the reference posterior of the test sums to one')
    end subroutine test_inpl_quadrature

    ! the response of an entry set on harmonic m: sum_j w_j exp(i m theta_j), theta_j = 2 pi (ind_j - 1) / n
    complex(dp) function harmonic( m, n, nent, inds, w ) result( h )
        integer, intent(in) :: m, n, nent, inds(:)
        real,    intent(in) :: w(:)
        integer :: j
        h = cmplx(0.d0,0.d0,dp)
        do j = 1,nent
            h = h + real(w(j),dp) * exp(cmplx(0.d0, real(m,dp) * 2.d0 * DPI * real(inds(j) - 1,dp) / real(n,dp), dp))
        enddo
    end function harmonic

    ! the same response of a full posterior over the n rotations
    complex(dp) function harmonic_row( m, n, p ) result( h )
        integer, intent(in) :: m, n
        real,    intent(in) :: p(n)
        integer :: r
        h = cmplx(0.d0,0.d0,dp)
        do r = 1,n
            h = h + real(p(r),dp) * exp(cmplx(0.d0, real(m,dp) * 2.d0 * DPI * real(r - 1,dp) / real(n,dp), dp))
        enddo
    end function harmonic_row

    ! p_r proportional to exp(-temp (dist_r - dist_min)), normalised
    subroutine posterior_of( n, dists, temp, p )
        integer, intent(in)  :: n
        real,    intent(in)  :: dists(n), temp
        real,    intent(out) :: p(n)
        p = exp(-temp * (dists - minval(dists)))
        p = p / sum(p)
    end subroutine posterior_of

    ! The quadrature's phase is one keyed variate per particle in [0,1): the same key gives the same phase, another
    ! particle another, and the family is its own (the assignment draw of the same particle differs)
    subroutine test_inpl_phase()
        type(rnd_key) :: scope
        real(dp)      :: v1, v1b, v2, va
        integer       :: ip
        logical       :: l_range
        write(*,'(A)') 'test_inpl_phase'
        scope = rnd_scope_key(20261113_int64, RND_PROG_REFINE2D, RND_PASS_ALIGN, 3)
        v1  = rnd_keyed(rnd_draw_key(scope, 1, RND_FAM_INPLQ))
        v1b = rnd_keyed(rnd_draw_key(scope, 1, RND_FAM_INPLQ))
        v2  = rnd_keyed(rnd_draw_key(scope, 2, RND_FAM_INPLQ))
        va  = rnd_keyed(rnd_draw_key(scope, 1, RND_FAM_ASSIGN))
        call assert_true(v1 == v1b, 'the same key gives the same phase')
        call assert_true(v1 /= v2, 'another particle gets another phase')
        call assert_true(v1 /= va, 'the phase family is not the assignment family')
        l_range = .true.
        do ip = 1,1000
            va = rnd_keyed(rnd_draw_key(scope, ip, RND_FAM_INPLQ))
            if( va < 0.d0 .or. va >= 1.d0 ) l_range = .false.
        enddo
        call assert_true(l_range, 'the phases of 1000 particles lie in [0,1)')
    end subroutine test_inpl_phase

    ! The batch's side channel: entries and weights per slot as set, a slot with no row or a row collapsed onto the
    ! committed rotation has no entries (the committed pose alone), a row collapsed onto another rotation keeps it as
    ! its one entry, the counters add the batch's rows, entries (a collapsed row counts one) and collapsed rows and
    ! persist over batches while begin_batch clears the slots
    subroutine test_inpl_insert_channel()
        integer, pointer :: nent(:)
        real,    pointer :: e3(:,:), w(:,:)
        type(prob_insert_inpl) :: ins
        integer(int64)         :: nrows, npose, nsingle
        real(dp)               :: neff_sum
        write(*,'(A)') 'test_inpl_insert_channel'
        call ins%new(4, 5)
        call ins%begin_batch
        call ins%set_spread(2, 3, [10., 20., 30.], [0.5, 0.25, 0.25], 7.)
        call ins%set_single(3, 1.5)
        call ins%end_batch(4)
        call ins%get_view(nent, e3, w)
        call assert_true(nent(1) == 0 .and. nent(2) == 3 .and. nent(3) == 0 .and. nent(4) == 0, 'a spread slot has its entries, the others none')
        call assert_true(all(abs(e3(1:3,2) - [10.,20.,30.]) < 1.e-6) .and. all(abs(w(1:3,2) - [0.5,0.25,0.25]) < 1.e-7), 'the entries are the angles and weights set')
        call ins%get_counts(nrows, npose, nsingle, neff_sum)
        call assert_true(nrows == 2_int64 .and. npose == 4_int64 .and. nsingle == 1_int64, 'two rows, four entries, one collapsed')
        call assert_real(8.5, real(neff_sum), 1.e-5, 'the effective numbers of the rows add')
        call ins%begin_batch
        call ins%get_view(nent, e3, w)
        call assert_true(all(nent == 0), 'a new batch starts every slot at the committed pose')
        call ins%set_spread(1, 2, [1., 2.], [0.5, 0.5], 2.)
        call ins%end_batch(2)
        call ins%get_counts(nrows, npose, nsingle, neff_sum)
        call assert_true(nrows == 3_int64 .and. npose == 6_int64 .and. nsingle == 1_int64, 'the counters persist over batches')
        ! a quadrature collapsed onto another rotation than the committed one keeps that rotation, at weight 1
        call ins%begin_batch
        call ins%set_spread(1, 1, [348.75], [1.], 1.)
        call ins%end_batch(1)
        call ins%get_view(nent, e3, w)
        call assert_true(nent(1) == 1 .and. abs(e3(1,1) - 348.75) < 1.e-6 .and. abs(w(1,1) - 1.) < 1.e-7, &
            &'a collapse onto another rotation is summed at that rotation, not at the committed pose')
        call ins%get_counts(nrows, npose, nsingle, neff_sum)
        call assert_true(nrows == 4_int64 .and. npose == 7_int64 .and. nsingle == 2_int64, &
            &'a collapse onto another rotation counts as one collapsed row and one entry')
        call ins%kill
    end subroutine test_inpl_insert_channel

    ! The teacher's rows (keep_batch_rows, get_posterior_row): each row's posterior over the classes at beta times the
    ! particle's temperature, the masses in descending order summing to one with no tail when every class is kept,
    ! the ratio exp(-T (L_2 - L_1)), the mode's class, distance, in-plane index and refined shift; a particle without
    ! a temperature read at its argmin; and the batch assigned from the kept rows as from the buffers
    subroutine test_dense_posterior_rows()
        real, parameter :: TEMP = 2., BETA = 0.5
        type(prob_candidate)  :: candidates(6)
        type(prob_row_record) :: rec
        integer               :: particle_indices(6), j
        real                  :: dists(NCLASSES), t_eff
        write(*,'(A)') 'test_dense_posterior_rows'
        params%refine = 'prob'
        call set_candidate(candidates(1),1,0.1)
        call set_candidate(candidates(2),2,0.9)
        call set_candidate(candidates(3),1,0.8)
        call set_candidate(candidates(4),2,0.2)
        call set_candidate(candidates(5),1,0.3)
        call set_candidate(candidates(6),2,0.4)
        candidates(4)%x      =  1.5
        candidates(4)%y      = -2.5
        candidates(4)%has_sh = .true.
        particle_indices = [1,1,2,2,3,3]
        call table%new_pipeline(params, build, pinds)
        table%temps = TEMP
        table%temps(3) = 0.
        do j = 1,size(candidates)
            call table%candidate_buffers(1)%append(particle_indices(j), candidates(j))
        enddo
        call table%keep_batch_rows(1, NPTCLS)
        t_eff = BETA * TEMP
        call table%get_posterior_row(1, BETA, 4, rec, dists)
        call assert_int(pinds(1), rec%iptcl, 'the row names its particle')
        call assert_real(t_eff, rec%temp, 1.e-6, 'the row is read at beta times the particle''s temperature')
        call assert_int(2, rec%nkept, 'every valid class is kept when kmax allows')
        call assert_true(rec%inds(1) == 1 .and. rec%inds(2) == 2, 'the classes in descending mass')
        call assert_real(1., rec%w(1) + rec%w(2), 1.e-5, 'the masses sum to one')
        call assert_real(0., rec%wtail, 1.e-5, 'and leave no tail')
        call assert_real(exp(-t_eff * 0.8), rec%w(2) / rec%w(1), 1.e-4, 'the masses follow exp(-T (L - L_min))')
        call assert_true(rec%imin == 1 .and. abs(rec%lmin - 0.1) < 1.e-6 .and. rec%inpl_mode == 1, 'the mode''s class, loss and rotation')
        call assert_true(.not. rec%has_sh, 'an unrefined mode carries no shift')
        call assert_true(all(abs(dists - [0.1, 0.9]) < 1.e-6), 'the whole row''s losses come back')
        call table%get_posterior_row(2, BETA, 1, rec)
        call assert_true(rec%nkept == 1 .and. rec%inds(1) == 2, 'kmax caps the kept classes')
        call assert_real(1. - rec%w(1), rec%wtail, 1.e-5, 'the tail holds what the kept class leaves')
        call assert_true(rec%has_sh .and. rec%x_mode == 1.5 .and. rec%y_mode == -2.5, 'a refined mode carries its shift')
        call table%get_posterior_row(3, BETA, 4, rec)
        call assert_true(rec%imin == 1 .and. abs(rec%w(1) - 1.) < 1.e-6, 'a particle without a temperature is read at its argmin')
        table%temps = 1.e9
        call table%open_assignment
        call table%assign_batch(1, NPTCLS)
        call table%close_assignment
        call assert_assignment('dense batch from kept rows',[1,2,1],[0.1,0.2,0.3],[0,0,0],[100.,100.,100.])
        call assert_shifts('dense batch from kept rows',[0.,1.5,0.],[0.,-2.5,0.],[.false.,.true.,.false.])
        call rec%kill
        call table%kill
    end subroutine test_dense_posterior_rows

    subroutine set_candidate( candidate, icls, dist )
        type(prob_candidate), intent(out) :: candidate
        integer,              intent(in)  :: icls
        real,                 intent(in)  :: dist
        candidate%iref = icls
        candidate%inpl = icls
        candidate%dist = dist
    end subroutine set_candidate

    ! the module's table as the pipeline's over the three particles: the candidates appended to the first thread
    ! buffer in the given order (as the fill appends them), the temperature sharp enough that the draw is the argmin
    ! (the distances differ by 0.1 or more), the one batch assigned
    subroutine assign_batch_of( particle_indices, candidates )
        integer,              intent(in) :: particle_indices(:)
        type(prob_candidate), intent(in) :: candidates(:)
        integer :: j
        if( size(particle_indices) /= size(candidates) ) THROW_HARD('candidate batch test size mismatch')
        call table%new_pipeline(params, build, pinds)
        table%temps = 1.e9
        do j = 1,size(candidates)
            call table%candidate_buffers(1)%append(particle_indices(j), candidates(j))
        enddo
        call table%open_assignment
        call table%assign_batch(1, NPTCLS)
        call table%close_assignment
    end subroutine assign_batch_of

    subroutine assert_assignment( label, expected_classes, expected_dists, expected_npeaks, expected_fracs )
        character(len=*), intent(in) :: label
        integer,          intent(in) :: expected_classes(NPTCLS)
        real,             intent(in) :: expected_dists(NPTCLS)
        integer,          intent(in) :: expected_npeaks(NPTCLS)
        real,             intent(in) :: expected_fracs(NPTCLS)
        call assert_true(all(table%assgn_map(:)%pind == pinds), label//': particle indices')
        call assert_true(all(table%assgn_map(:)%icls == expected_classes), label//': best class per particle')
        call assert_true(all(abs(table%assgn_map(:)%dist - expected_dists) <= 1.e-6), label//': distance of the best class')
        call assert_true(all(table%assgn_map(:)%inpl == expected_classes), label//': in-plane index of the best class')
        call assert_true(all(table%assgn_map(:)%npeaks == expected_npeaks), label//': peak count')
        call assert_true(all(abs(table%assgn_map(:)%frac - expected_fracs) <= 1.e-6), label//': evaluated fraction')
    end subroutine assert_assignment

    subroutine assert_shifts( label, expected_x, expected_y, expected_has_sh )
        character(len=*), intent(in) :: label
        real,             intent(in) :: expected_x(NPTCLS), expected_y(NPTCLS)
        logical,          intent(in) :: expected_has_sh(NPTCLS)
        call assert_true(all(table%assgn_map(:)%x == expected_x) .and. all(table%assgn_map(:)%y == expected_y),&
            &label//': shifts of the assigned candidates')
        call assert_true(all(table%assgn_map(:)%has_sh .eqv. expected_has_sh), label//': shift flags')
    end subroutine assert_shifts

end module simple_eul_prob_tab2D_tester
