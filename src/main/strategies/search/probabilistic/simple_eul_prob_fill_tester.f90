!@descr: unit tests of the dense table's fill on the matching device: on its stand-in against the block fill, on the GPU against the stand-in
! The benchmark's fill harness (synthetic references and planted particles at small polar sizes, the map path) runs
! the batch pipeline through the block fill and through the matching device's fill.
module simple_eul_prob_fill_tester
use, intrinsic :: iso_fortran_env, only: int64
use simple_compute_route,          only: gpu_route_built
use simple_gpu_device,             only: gpu_device
use simple_polar_matching_bench,   only: polar_matching_bench, pmb_fill_result, compare_fill_results, kill_fill_result, &
    &pmb_fill_closeness, fill_results_closeness, PMB_ROUTE_3D_DENSE, PMB_NDIFF, PMB_DEVICE_MATCH_HOST, PMB_DEVICE_MATCH_GPU,&
    &PMB_ROUTE_3D_NEIGH, PMB_ROUTE_3D_STATE, PMB_ROUTE_3D_GEOM, PMB_ROUTE_3D_VIEW
use simple_pftc_device,            only: pftc_state_probe
use simple_test_utils,             only: assert_true, assert_int
implicit none
private
public :: run_all_eul_prob_fill_tests, run_all_eul_prob_fill_matrix_tests

! the matching route's harness: directions enough for several refined pairs a particle; the GPU's particles and team
integer,          parameter :: NSPACE_FLOW      = 90
integer,          parameter :: NSPACE_FLOW_FAST = 40
integer,          parameter :: NPTCLS_FLOW      = 48, NTHR_TEAM = 4
! the changed-draw rule's cap a table
integer,          parameter :: CHANGED_PER_10000 = 10, CHANGED_SMALL = 2
! float32 against double: the bound of a row no search touched against the block kernel's
double precision, parameter :: CLOSE_TOL = 2.d-6
! the GPU's fill against the stand-in's: a refined shift (an extra's too, refined alike) and a shift width in pixels
double precision, parameter :: SHIFT_TOL = 2.d-5, WIDTH_TOL = 3.d-3

contains

    ! the fast gate's case: one state on the stand-in
    subroutine run_all_eul_prob_fill_tests()
        write(*,'(A)') '**** running all fill tests ****'
        call test_flow_fill_standin(1, NSPACE_FLOW_FAST, 6, .false.)
        call test_states_behind(3, NSPACE_FLOW, 36) ! enough particles for every state to have a population, pools larger than a probe
        call test_states_behind(1, NSPACE_FLOW_FAST, 6)
        call test_neigh_match(PMB_ROUTE_3D_NEIGH, 'snhc', 1, NSPACE_FLOW_FAST, 6, .false.)
        call test_neigh_match(PMB_ROUTE_3D_STATE, '', 1, NSPACE_FLOW_FAST, 6, .false.)
        call test_view_seeds(1, NSPACE_FLOW_FAST, 6)
    end subroutine run_all_eul_prob_fill_tests

    ! the nightly matrix: one, two and three states on the stand-in, and on the GPU where this process can use one
    subroutine run_all_eul_prob_fill_matrix_tests()
        integer :: nstates
        write(*,'(A)') '**** running all fill matrix tests ****'
        do nstates = 1, 3
            call test_flow_fill_standin(nstates, NSPACE_FLOW, NPTCLS_FLOW, .true.)
        enddo
        do nstates = 1, 3
            call test_flow_fill_gpu(nstates)
        enddo
        ! the neighbourhood table: the stochastic modes without shifts, the state mode, the cone mode
        do nstates = 1, 2
            call test_neigh_match(PMB_ROUTE_3D_NEIGH, 'shc',  nstates, NSPACE_FLOW, NPTCLS_FLOW, .true.)
            call test_neigh_match(PMB_ROUTE_3D_NEIGH, 'snhc', nstates, NSPACE_FLOW, NPTCLS_FLOW, .true.)
            call test_neigh_match(PMB_ROUTE_3D_STATE, '',     nstates, NSPACE_FLOW, NPTCLS_FLOW, .true.)
            call test_neigh_match(PMB_ROUTE_3D_GEOM,  '',     nstates, NSPACE_FLOW, NPTCLS_FLOW, .true.)
            call test_view_seeds(nstates, NSPACE_FLOW, NPTCLS_FLOW)
        enddo
    end subroutine run_all_eul_prob_fill_matrix_tests

    ! The image-scored seeds of the continuous view solve are chosen by one rule on both routes: the host's fill and
    ! the matching device's stand-in refine npeaks_inpl directions a particle and state, the same ones but for the
    ! screens' different lattices, and both find the planted reference. The host's fill is the same at a team
    subroutine test_view_seeds( nstates, nspace, nptcls )
        integer, intent(in) :: nstates, nspace, nptcls
        integer,                     parameter           :: NFIT   = 10  ! npeaks_inpl's default
        real,                        parameter           :: SHARED = 0.8 ! of the refined directions, on both routes
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result) :: cpu, team, dev
        character(len=48)     :: label
        integer               :: i, is, i1, i2, itrue, nwrong(2), nboth, nall, ntrue(2), ndiff(PMB_NDIFF)
        write(label,'(I0,A,I0,A)') nstates, ' state(s), ', nptcls, ' particles'
        write(*,'(A)') 'test_view_seeds: '//trim(label)
        allocate(bench)
        call bench%new(nspace, nstates, nptcls, NTHR_TEAM, .true., .false., .false., 0, fills_route=PMB_ROUTE_3D_VIEW,&
            &device=PMB_DEVICE_MATCH_HOST, small=.true., planted=.true.)
        call bench%run_fill(1, nptcls, 1, cpu)
        call bench%run_fill(NTHR_TEAM, max(1, nptcls/2), 1, team)
        call bench%run_fill(1, nptcls, 1, dev, l_flow=.true.)
        call bench%kill
        nwrong = 0; nboth = 0; nall = 0; ntrue = 0
        do i = 1, nptcls
            do is = 1, nstates
                i1 = (is - 1) * nspace + 1
                i2 = is * nspace
                if( count(cpu%inpls(i1:i2,i) > 0) /= NFIT ) nwrong(1) = nwrong(1) + 1
                if( count(dev%inpls(i1:i2,i) > 0) /= NFIT ) nwrong(2) = nwrong(2) + 1
                nboth = nboth + count(cpu%inpls(i1:i2,i) > 0 .and. dev%inpls(i1:i2,i) > 0)
                nall  = nall  + NFIT
            enddo
            itrue = 1 + mod(7 * i, cpu%nrefs)
            if( cpu%inpls(itrue,i) > 0 ) ntrue(1) = ntrue(1) + 1
            if( dev%inpls(itrue,i) > 0 ) ntrue(2) = ntrue(2) + 1
        enddo
        write(*,'(A,I0,A,I0,A,I0,A,I0)') '    refined on both routes ', nboth, ' of ', nall, '; the planted reference refined: host ',&
            &ntrue(1), ', device ', ntrue(2)
        call assert_int(0, nwrong(1), 'the host refines npeaks_inpl directions a particle and state; '//trim(label))
        call assert_int(0, nwrong(2), 'and so does the matching device; '//trim(label))
        call assert_true(real(nboth) >= SHARED * real(nall), 'the two routes refine the same directions; '//trim(label))
        call assert_true(abs(ntrue(1) - ntrue(2)) <= 1, 'the planted reference is refined on both alike; '//trim(label))
        call compare_fill_results(cpu, team, ndiff)
        call assert_true(all(ndiff == 0), 'the host''s seeds are the same at a team and in two batches; '//trim(label))
        call kill_fill_result(cpu)
        call kill_fill_result(team)
        call kill_fill_result(dev)
        deallocate(bench)
    end subroutine test_view_seeds

    ! A neighbourhood route's fill on the matching device (walk: a stochastic mode without shifts; otherwise the
    ! state or the cone mode on the map path). On the stand-in against the host's fill: the stochastic modes keep
    ! the host's references but for a draw at a boundary, their rows within float32; the cone mode keeps no
    ! reference outside the host's cone; the state mode, which scores every reference where the host pools cells,
    ! finds the planted reference for no fewer particles. On the GPU (l_gpu, where one is usable) against the
    ! stand-in: the same bytes again and at a team, and the dense fill's bounds
    subroutine test_neigh_match( route, walk, nstates, nspace, nptcls, l_gpu )
        integer,          intent(in) :: route, nstates, nspace, nptcls
        character(len=*), intent(in) :: walk
        logical,          intent(in) :: l_gpu
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result)    :: cpu, host, one, again, team
        type(pmb_fill_closeness) :: close
        type(gpu_device)         :: gpu
        character(len=64)        :: label
        integer                  :: i, iref, nboth, nonly_cpu, nonly_host, nchanged, ntrue(2), ndiff(PMB_NDIFF), itrue
        real                     :: worst
        logical                  :: l_walk, l_usable
        l_walk = len_trim(walk) > 0
        write(label,'(A,A,A,I0,A,I0,A)') trim(merge('walk ', 'route', l_walk)), ' '//trim(walk)//trim(merge('     ', 'state', l_walk .or.&
            &route /= PMB_ROUTE_3D_STATE))//trim(merge('    ', 'cone', route /= PMB_ROUTE_3D_GEOM)), ', ', nstates, ' state(s), ', nptcls, ' particles'
        write(*,'(A)') 'test_neigh_match: '//trim(label)
        allocate(bench)
        call new_bench(PMB_DEVICE_MATCH_HOST, 1)
        call bench%run_fill(1, nptcls, 1, cpu)
        call bench%run_fill(1, nptcls, 1, host, l_flow=.true.)
        call bench%kill
        nboth = 0; nonly_cpu = 0; nonly_host = 0; nchanged = 0; ntrue = 0; worst = 0.
        do i = 1, cpu%nptcls
            do iref = 1, cpu%nrefs
                if( cpu%inpls(iref,i) > 0 .and. host%inpls(iref,i) > 0 )then
                    nboth = nboth + 1
                    if( all(cpu%shifts(:,iref,i) == 0.) .and. all(host%shifts(:,iref,i) == 0.) )then
                        if( cpu%inpls(iref,i) /= host%inpls(iref,i) )then
                            nchanged = nchanged + 1
                        else
                            worst = max(worst, abs(cpu%dists(iref,i) - host%dists(iref,i)) / max(1., cpu%dists(iref,i)))
                        endif
                    endif
                else if( cpu%inpls(iref,i) > 0 )then
                    nonly_cpu = nonly_cpu + 1
                else if( host%inpls(iref,i) > 0 )then
                    nonly_host = nonly_host + 1
                endif
            enddo
            itrue = 1 + mod(7 * i, cpu%nrefs)
            if( minloc(cpu%dists(:,i),  dim=1) == itrue ) ntrue(1) = ntrue(1) + 1
            if( minloc(host%dists(:,i), dim=1) == itrue ) ntrue(2) = ntrue(2) + 1
        enddo
        write(*,'(A,I0,A,I0,A,I0,A,I0,A,ES9.2,A,I0,A,I0)') '    candidates of both ', nboth, ', of the host''s fill alone ', nonly_cpu,&
            &', of the device''s alone ', nonly_host, '; unrefined with another draw ', nchanged, ', largest loss difference ', worst,&
            &'; best is the planted reference: host ', ntrue(1), ', device ', ntrue(2)
        call assert_true(all(cpu%temps == host%temps), 'the temperatures are the host''s; '//trim(label))
        call assert_true(nboth > 0, 'candidates were kept on both routes; '//trim(label))
        call assert_true(10000 * (nchanged - CHANGED_SMALL) <= CHANGED_PER_10000 * nboth,&
            &'an unrefined candidate has the host''s drawn rotation but for the changed-draw rule; '//trim(label))
        call assert_true(dble(worst) <= CLOSE_TOL, 'and its loss within float32; '//trim(label))
        if( l_walk )then
            call assert_true(nonly_cpu + nonly_host <= CHANGED_SMALL + 2 * nchanged,&
                &'the walk keeps the host''s references but for a draw at a boundary; '//trim(label))
            call assert_true(count(cpu%assign_ref /= host%assign_ref) <= CHANGED_SMALL + nchanged,&
                &'and assigns the host''s references but for those; '//trim(label))
        else if( route == PMB_ROUTE_3D_GEOM )then
            call assert_int(0, nonly_host, 'no candidate lies outside the host''s cone; '//trim(label))
        else
            call assert_true(ntrue(2) >= ntrue(1), 'the planted reference is the best for no fewer particles; '//trim(label))
        endif
        l_usable = .false.
        if( l_gpu .and. gpu_route_built() )then
            call gpu%new
            l_usable = gpu%is_usable()
            call gpu%kill
        endif
        if( l_usable )then
            call new_bench(PMB_DEVICE_MATCH_GPU, NTHR_TEAM)
            call bench%run_fill(1, nptcls, 1, one, l_flow=.true.)
            call bench%run_fill(1, nptcls, 1, again, l_flow=.true.)
            call bench%run_fill(NTHR_TEAM, nptcls, 1, team, l_flow=.true.)
            call bench%kill
            call compare_fill_results(one, again, ndiff)
            call assert_true(all(ndiff == 0), 'the GPU''s table is the same bytes when run again; '//trim(label))
            call compare_fill_results(one, team, ndiff)
            call assert_true(all(ndiff == 0), 'the GPU''s table is the same bytes at one thread and at a team; '//trim(label))
            call compare_fill_results(host, one, ndiff)
            call fill_results_closeness(host, one, close)
            write(*,'(A,7(1X,I0),A,I0)') '    GPU against stand-in, entries differing (dists inpls shifts temps seeds assignment extras):',&
                &ndiff, ' of ', host%nentries
            write(*,'(A,6(1X,ES9.2),A,3(1X,I0))') '    largest differences (distance, refined shift, assignment, extra''s shift,&
                & extra''s weight, width):', close%dist, close%shift, close%assign, close%extras_shift, close%extras_weight, close%width,&
                &'; refined in one only, other reference, other rotation assigned', close%nrows_refine, close%nassign_ref, close%nassign_inpl
            call assert_true(ndiff(4) == 0 .and. ndiff(5) == 0, 'temperatures and seeds are the host''s on either device; '//trim(label))
            call assert_true(close%nrows_inpl <= CHANGED_SMALL + (CHANGED_PER_10000 * host%nentries) / 10000,&
                &'the candidates that differ between the devices are within the changed-draw rule''s cap; '//trim(label))
            call assert_true(close%nrows_refine <= CHANGED_SMALL, 'the devices refine the same pairs; '//trim(label))
            call assert_true(close%nassign_ref + close%nassign_inpl <= CHANGED_SMALL, 'the devices assign the same poses; '//trim(label))
            call assert_true(max(close%dist, close%assign) <= CLOSE_TOL, 'distances and assignments agree within 2e-6; '//trim(label))
            call assert_true(close%extras_weight <= extras_weight_tol(host),&
                &'extras'' weights agree within the largest temperature times float32''s epsilon; '//trim(label))
            call assert_true(max(close%shift, close%extras_shift) <= SHIFT_TOL .and. close%width <= WIDTH_TOL,&
                &'refined shifts and extras'' shifts within 2e-5 pixels and widths within 3e-3; '//trim(label))
            call kill_fill_result(one)
            call kill_fill_result(again)
            call kill_fill_result(team)
        else if( l_gpu )then
            write(*,'(A)') '    the GPU''s fill: skipped, no usable GPU in this build'
        endif
        call kill_fill_result(cpu)
        call kill_fill_result(host)
        deallocate(bench)

    contains

        subroutine new_bench( device, nthr )
            integer, intent(in) :: device, nthr
            if( l_walk )then
                call bench%new(nspace, nstates, nptcls, nthr, .true., .false., .false., 0, fills_route=route, device=device,&
                    &small=.true., planted=.true., walk=walk)
            else
                call bench%new(nspace, nstates, nptcls, nthr, .true., .false., .false., 0, fills_route=route, device=device,&
                    &small=.true., planted=.true.)
            endif
        end subroutine new_bench

    end subroutine test_neigh_match

    ! The fill on the matching device's stand-in against the block fill, on the small harness with planted
    ! particles. A row no search touched is the block fill's: its loss within float32, its drawn rotation but for
    ! the changed-draw rule. Both screen the same pairs on the same lattices and bands, and refine them by different
    ! means, each from the whole band's best rotation at the screen's shift: on the window the best pairs are a nat
    ! apart, either way, for few particles; on the disk, whose screen has half the band, this fill's best pair is
    ! worse by a nat for few; and the planted reference is the best pair equally often. The counts by kind are
    ! printed. A loss times the particle's temperature is in nats
    subroutine test_flow_fill_standin( nstates, nspace, nptcls, l_judge )
        integer, intent(in) :: nstates, nspace, nptcls
        logical, intent(in) :: l_judge ! the particles are many enough for the counts to be compared
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result) :: res_cpu, res_flow
        character(len=32)     :: label
        real                  :: best_cpu, best_flow, dnats, worst
        integer               :: i, iref, nrows, nchanged, nworse(2), nbetter(2), nkind(2), ntrue(2), nrefined, ik, itrue
        logical               :: l_cpu, l_flow, l_temps
        write(label,'(I0,A,I0,A)') nstates, ' state(s), ', nptcls, ' particles'
        write(*,'(A)') 'test_flow_fill_standin: '//trim(label)
        allocate(bench)
        call bench%new(nspace, nstates, nptcls, 1, .true., .false., .false., 0, fills_route=PMB_ROUTE_3D_DENSE,&
            &device=PMB_DEVICE_MATCH_HOST, small=.true., planted=.true.)
        call bench%run_fill(1, nptcls, 1, res_cpu)
        call bench%run_fill(1, nptcls, 1, res_flow, l_flow=.true.)
        nrows    = 0
        nchanged = 0
        nworse   = 0
        nbetter  = 0
        nkind    = 0
        ntrue    = 0
        nrefined = 0
        worst    = 0.
        l_temps  = all(res_cpu%temps == res_flow%temps)
        do i = 1, res_cpu%nptcls
            best_cpu  = huge(best_cpu)
            best_flow = huge(best_flow)
            do iref = 1, res_cpu%nrefs
                l_cpu     = all(res_cpu%shifts(:,iref,i)  < huge(1.))
                l_flow    = all(res_flow%shifts(:,iref,i) < huge(1.))
                best_cpu  = min(best_cpu,  res_cpu%dists(iref,i))
                best_flow = min(best_flow, res_flow%dists(iref,i))
                if( l_flow ) nrefined = nrefined + 1
                if( l_cpu .or. l_flow ) cycle
                nrows = nrows + 1
                if( res_cpu%inpls(iref,i) /= res_flow%inpls(iref,i) )then
                    nchanged = nchanged + 1
                else
                    worst = max(worst, abs(res_cpu%dists(iref,i) - res_flow%dists(iref,i)) / max(1., res_cpu%dists(iref,i)))
                endif
            enddo
            ! the harness's even particles search the window, its odd ones, not yet centred, the disk
            ik        = merge(1, 2, mod(i,2) == 0)
            nkind(ik) = nkind(ik) + 1
            dnats     = (best_flow - best_cpu) * res_cpu%temps(i)
            if( dnats >  1. ) nworse(ik)  = nworse(ik)  + 1
            if( dnats < -1. ) nbetter(ik) = nbetter(ik) + 1
            ! the planted reference, as the harness plants it
            itrue = 1 + mod(7 * i, res_cpu%nrefs)
            if( minloc(res_cpu%dists(:,i),  dim=1) == itrue ) ntrue(1) = ntrue(1) + 1
            if( minloc(res_flow%dists(:,i), dim=1) == itrue ) ntrue(2) = ntrue(2) + 1
        enddo
        write(*,'(A,I0,A,I0,A,ES9.2,A,I0,A,I0,A)') '    rows no search touched ', nrows, ', other draws ', nchanged,&
            &', largest loss difference ', worst, '; refined ', nrefined, ' at ', res_cpu%projs_ns, ' a particle'
        write(*,'(A,2(I0,A,I0,A,I0,A),I0,A,I0)') '    best pair worse, better by a nat: window ', nworse(1), ', ', nbetter(1), ' of ',&
            &nkind(1), '; disk ', nworse(2), ', ', nbetter(2), ' of ', nkind(2), '; best pair is the planted reference: block fill ',&
            &ntrue(1), ', this ', ntrue(2)
        call assert_true(l_temps, 'the temperatures are the block fill''s; '//trim(label))
        call assert_true(nrows > 0 .and. nrefined > 0, 'rows were drawn and pairs refined; '//trim(label))
        call assert_true(10000 * (nchanged - CHANGED_SMALL) <= CHANGED_PER_10000 * nrows,&
            &'a row no search touched has the block fill''s drawn rotation but for the changed-draw rule; '//trim(label))
        call assert_true(dble(worst) <= CLOSE_TOL, 'and its loss within float32; '//trim(label))
        if( l_judge )then
            call assert_true(6 * (nworse(1) + nbetter(1)) <= nkind(1), 'on the window the best pairs are a nat apart for few particles; '//trim(label))
            call assert_true(6 * nworse(2) <= nkind(2), 'on the disk the best pair is worse by a nat for few particles; '//trim(label))
            call assert_true(16 * abs(ntrue(2) - ntrue(1)) <= nptcls, 'the best pair is the planted reference equally often; '//trim(label))
        endif
        call kill_fill_result(res_cpu)
        call kill_fill_result(res_flow)
        call bench%kill
        deallocate(bench)
    end subroutine test_flow_fill_standin

    ! The host's fill under a margin on the states, against the same fill without one. Under a vanishing margin every
    ! state but the one ahead keeps its probe alone, which gives the pairs screened exactly, and the pairs of the state
    ! ahead are the same bytes. A margin no state reaches, and any with one state,
    ! changes nothing
    subroutine test_states_behind( nstates, nspace, nptcls )
        integer, intent(in) :: nstates, nspace, nptcls
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result) :: whole, cut, wide
        integer(int64)        :: nexpected
        integer               :: ndiff(PMB_NDIFF), i, is, r1, r2, nsame
        write(*,'(A,I0,A)') 'test_states_behind, ', nstates, ' state(s)'
        allocate(bench)
        call bench%new(nspace, nstates, nptcls, 1, .true., .false., .false., 0, fills_route=PMB_ROUTE_3D_DENSE, small=.true.,&
            &planted=.true.)
        call bench%run_fill(1, nptcls, 1, whole, state_cut=0.)
        call bench%run_fill(1, nptcls, 1, cut,   state_cut=1.e-6)
        call bench%run_fill(1, nptcls, 1, wide,  state_cut=1.e30)
        write(*,'(A,3(1X,I0))') '    pairs screened without a margin, under a vanishing one, under a margin out of reach:', whole%nscreened,&
            &cut%nscreened, wide%nscreened
        call compare_fill_results(whole, wide, ndiff)
        call assert_true(all(ndiff == 0) .and. whole%nscreened == wide%nscreened, 'a margin no state reaches changes nothing')
        if( nstates == 1 )then
            call compare_fill_results(whole, cut, ndiff)
            call assert_true(all(ndiff == 0) .and. whole%nscreened == cut%nscreened, 'one state is never cut')
        else
            nexpected = whole%nscreened / nstates + int(nptcls * (nstates - 1) * pftc_state_probe(nstates), int64)
            call assert_true(nexpected < whole%nscreened, 'the pools are larger than the probes')
            call assert_true(cut%nscreened == nexpected, 'the states behind are screened no further than their probes, the one ahead whole')
            nsame = 0
            do i = 1, nptcls
                do is = 1, nstates
                    r1 = (is - 1) * nspace + 1
                    r2 = is * nspace
                    if( all(whole%dists(r1:r2,i) == cut%dists(r1:r2,i)) .and. all(whole%shifts(:,r1:r2,i) == cut%shifts(:,r1:r2,i)) )then
                        nsame = nsame + 1
                        exit
                    endif
                enddo
            enddo
            call assert_int(nptcls, nsame, 'the pairs of every particle''s state ahead are the same bytes')
        endif
        call kill_fill_result(whole)
        call kill_fill_result(cut)
        call kill_fill_result(wide)
        call bench%kill
        deallocate(bench)
    end subroutine test_states_behind

    ! The fill on the GPU's matching device, nstates states (skipped where this process cannot use one): the table
    ! at one thread, the same again, and at a team of four are the same bytes. Against the stand-in's table: the
    ! temperatures and seeds are the host's, the drawn rotations differ within the changed-draw rule's cap, the
    ! entries refined, the assigned poses and the extras are the same but for CHANGED_SMALL of each, their numbers
    ! within float32's bounds
    subroutine test_flow_fill_gpu( nstates )
        integer, intent(in) :: nstates
        class(polar_matching_bench), allocatable, target :: bench
        type(pmb_fill_result)    :: host, one, again, team
        type(gpu_device)         :: gpu
        type(pmb_fill_closeness) :: close
        integer                  :: ndiff(PMB_NDIFF)
        if( .not. gpu_route_built() )then
            write(*,'(A)') 'test_flow_fill_gpu: skipped, built without MLX'
            return
        endif
        call gpu%new
        if( .not. gpu%is_usable() )then
            write(*,'(A)') 'test_flow_fill_gpu: skipped, '//gpu%why_not()
            return
        endif
        call gpu%kill
        write(*,'(A,I0,A)') 'test_flow_fill_gpu, ', nstates, ' state(s)'
        allocate(bench)
        call bench%new(NSPACE_FLOW, nstates, NPTCLS_FLOW, NTHR_TEAM, .true., .false., .false., 0, fills_route=PMB_ROUTE_3D_DENSE,&
            &device=PMB_DEVICE_MATCH_HOST, small=.true., planted=.true.)
        call bench%run_fill(1, NPTCLS_FLOW, 1, host, l_flow=.true.)
        call bench%kill
        call bench%new(NSPACE_FLOW, nstates, NPTCLS_FLOW, NTHR_TEAM, .true., .false., .false., 0, fills_route=PMB_ROUTE_3D_DENSE,&
            &device=PMB_DEVICE_MATCH_GPU, small=.true., planted=.true.)
        call bench%run_fill(1, NPTCLS_FLOW, 1, one, l_flow=.true.)
        call bench%run_fill(1, NPTCLS_FLOW, 1, again, l_flow=.true.)
        call bench%run_fill(NTHR_TEAM, NPTCLS_FLOW, 1, team, l_flow=.true.)
        call compare_fill_results(one, again, ndiff)
        call assert_true(all(ndiff == 0), 'the GPU route''s table is the same bytes when run again')
        call compare_fill_results(one, team, ndiff)
        call assert_true(all(ndiff == 0), 'the GPU route''s table is the same bytes at one thread and at a team')
        call compare_fill_results(host, one, ndiff)
        write(*,'(A,7(1X,I0),A,I0)') 'GPU against stand-in, entries differing (dists inpls shifts temps seeds assignment extras):',&
            &ndiff, ' of ', host%nentries
        call assert_true(ndiff(4) == 0 .and. ndiff(5) == 0, 'temperatures and seeds are the host''s on either device')
        call assert_true(ndiff(2) <= CHANGED_SMALL + (CHANGED_PER_10000 * host%nentries) / 10000,&
            &'the in-plane indices that differ between the devices are within the changed-draw rule''s cap')
        call fill_results_closeness(host, one, close)
        write(*,'(A,6(1X,ES9.2))') 'GPU against stand-in, largest differences (row distance, refined shift, assignment,&
            & extra''s shift, extra''s weight, width):', close%dist, close%shift, close%assign, close%extras_shift,&
            &close%extras_weight, close%width
        call assert_true(close%nrows_refine <= CHANGED_SMALL, 'the devices refine the same entries, but for a draw at a boundary')
        call assert_true(close%nassign_ref + close%nassign_inpl <= CHANGED_SMALL,&
            &'the devices assign the same reference and in-plane index, but for a draw at a boundary')
        call assert_true(close%nextras_id <= CHANGED_SMALL, 'the devices'' extras are the same poses, but for a draw at a boundary')
        call assert_true(max(close%dist, close%assign) <= CLOSE_TOL, 'distances and assignments of the same pose agree within 2e-6')
        call assert_true(close%extras_weight <= extras_weight_tol(host),&
            &'extras'' weights of the same pose agree within the largest temperature times float32''s epsilon')
        call assert_true(max(close%shift, close%extras_shift) <= SHIFT_TOL,&
            &'refined shifts of the same pair and extras'' shifts of the same pose agree within 2e-5 pixels')
        call assert_true(close%width <= WIDTH_TOL, 'the assignments'' shift widths of the same pose agree within 3e-3 pixels')
        call kill_fill_result(host)
        call kill_fill_result(one)
        call kill_fill_result(again)
        call kill_fill_result(team)
        call bench%kill
        deallocate(bench)
    end subroutine test_flow_fill_gpu

    ! An extra's weight is exp(-temp (dist - dist_min)): its error is the temperature times the error of the gap,
    ! which float32 rounds at its epsilon
    double precision function extras_weight_tol( res ) result( tol )
        type(pmb_fill_result), intent(in) :: res
        tol = dble(epsilon(1.)) * max(0.d0, dble(maxval(res%temps)))
    end function extras_weight_tol

end module simple_eul_prob_fill_tester
