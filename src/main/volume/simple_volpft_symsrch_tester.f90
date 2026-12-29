!@descr: tests of the polar volume symmetry-axis search: the grid candidates it keeps and the frame it returns
submodule (simple_volpft_symsrch) simple_volpft_symsrch_tester
use simple_test_utils, only: assert_int, assert_real, assert_true
implicit none

! blob centres in pixels in the frame of the group, at five radii and off every axis
real, parameter :: OFF_AXIS(3,5)   = reshape([9.,2.,3., -3.,7.,5., 4.,-6.,8., 2.,3.,-11., -7.,-4.,-2.], [3,5])
! a blob on a fourfold axis of o, which the group carries onto an octahedron, and one off every axis
real, parameter :: OCTAHEDRON(3,2) = reshape([11.,0.,0., 9.,2.,3.], [3,2])
! Euler angles of a frame far from the grid's frames, and of one of o that is missed when the grid ranks its
! directions at one angle about the axis
real, parameter :: FAR_FRAME(3) = [37., 58., 11.], MISSED_FRAME(3) = [48., 137., 312.]
! low-pass limits in A: the coarse one keeps a search short that scans the angle about the axis on every direction
real, parameter :: LP_FINE = 10., LP_COARSE = 24.

contains

    ! the fast gate: the cyclic search on one thread and a team, and a team's search of a group that scans the angle
    module subroutine run_all_volpft_symsrch_tests()
        write(*,'(A)') '**** running all symmetry-axis candidate tests ****'
        call test_distinct_scored_candidates()
        call test_refined_frame('c3', OFF_AXIS, FAR_FRAME, LP_FINE, .true.)
        call test_refined_frame('d2', OFF_AXIS, FAR_FRAME, LP_COARSE, .false.)
    end subroutine run_all_volpft_symsrch_tests

    ! the library tier: groups whose grid scans the angle about the axis, at the fine band, on one thread and a team
    module subroutine run_all_volpft_symsrch_lib_tests()
        write(*,'(A)') '**** running all symmetry-axis frame tests ****'
        call test_refined_frame('d2', OFF_AXIS, FAR_FRAME, LP_FINE, .true.)
        call test_refined_frame('o', OCTAHEDRON, MISSED_FRAME, LP_FINE, .true.)
    end subroutine run_all_volpft_symsrch_lib_tests

    subroutine test_distinct_scored_candidates()
        integer, parameter :: NAXES = 24, NSCORED = 20
        ! Binary fractions give exact scores; the descending indices are ordered by hand.
        real,        parameter   :: SCORES(NSCORED)  = real([1,17,3,15,5,13,20,7,14,4,12,10,19,2,11,9,18,6,16,8]) / 32.
        integer,     parameter   :: EXPECTED_TOP(10) = [7,13,17,2,19,4,9,6,11,15]
        class(oris), allocatable :: espace, candidates
        integer,     allocatable :: ranked(:)
        integer :: i
        real    :: euler(3), input_axes(3,NAXES)
        write(*,'(A)') 'test_distinct_scored_candidates'
        allocate(espace, candidates)
        call espace%new(NAXES, is_ptcl=.false.)
        do i = 1, NAXES
            call espace%set_euler(i, real([7*i,10+i,3*i]))
            ! set_euler canonicalizes through a rotation matrix; retain the stored input exactly.
            input_axes(:,i) = espace%get_euler(i)
        enddo
        call fill_symaxis_candidates(espace, [1,NSCORED], SCORES, candidates)
        do i = 1, NSCORED
            euler = candidates%get_euler(i)
            call assert_true(all(euler == input_axes(:,i)), 'each scored candidate keeps its own axis')
            call assert_real(SCORES(i), candidates%get(i,'corr'), 0., 'each candidate keeps its own exact score')
        enddo
        do i = NSCORED+1, NAXES
            call assert_real(-1., candidates%get(i,'corr'), 0., 'unsearched axes remain excluded from refinement')
        enddo
        ranked = candidates%order()
        call assert_int(size(EXPECTED_TOP), NBEST, 'the symmetry search refines ten coarse candidates')
        do i = 1, size(EXPECTED_TOP)
            call assert_int(EXPECTED_TOP(i), ranked(i), 'refinement starts are the ten highest-scoring axes')
        enddo
        call candidates%kill
        call espace%kill
        deallocate(espace, candidates, ranked)
    end subroutine test_distinct_scored_candidates

    ! A volume of Gaussian blobs with the symmetry of pgrp in a known frame. A team of four has to return a frame in
    ! which the group's operations carry the blobs onto each other, and with l_serial one thread the same frame
    subroutine test_refined_frame( pgrp, centres, frame_eul, lp, l_serial )
        use simple_projector, only: projector
        !$ use omp_lib,       only: omp_get_max_threads, omp_set_num_threads
        character(len=*), intent(in) :: pgrp
        real,             intent(in) :: centres(:,:), frame_eul(3), lp
        logical,          intent(in) :: l_serial
        integer, parameter :: BOX = 48
        real,    parameter :: SMPD = 2., SIGMA = 1.8, HP = 40.
        ! pixels: a quarter of a degree at the outermost blob
        real,             parameter   :: MAXDISP = 0.05
        class(projector), allocatable :: vol
        real,             allocatable :: pos(:,:), ops(:,:,:)
        real,             pointer     :: rmat_ptr(:,:,:)
        type(sym) :: symobj
        type(ori) :: o, symaxis
        real      :: frame(3,3), found(3,3), x(3), eul_serial(3), eul_team(3), disp
        integer   :: nops, nblobs, isym, iblob, npos, i, j, k, ipos, previous
        write(*,'(A)') 'test_refined_frame '//pgrp
        call symobj%new(pgrp)
        nops   = symobj%get_nsym()
        nblobs = size(centres, 2)
        npos   = nops * nblobs
        allocate(ops(3,3,nops), pos(3,npos))
        frame = euler2m(frame_eul)
        do isym = 1, nops
            call symobj%get_symori(isym, o)
            ops(:,:,isym) = o%get_mat()
            do iblob = 1, nblobs
                pos(:,(isym-1)*nblobs+iblob) = matmul(transpose(frame), matmul(ops(:,:,isym), centres(:,iblob)))
            enddo
        enddo
        allocate(vol)
        call vol%new([BOX,BOX,BOX], SMPD)
        call vol%get_rmat_ptr(rmat_ptr)
        do k = 1, BOX
            do j = 1, BOX
                do i = 1, BOX
                    x = real([i,j,k] - (BOX/2 + 1))
                    rmat_ptr(i,j,k) = 0.
                    do ipos = 1, npos
                        rmat_ptr(i,j,k) = rmat_ptr(i,j,k) + exp(-sum((x - pos(:,ipos))**2) / (2. * SIGMA**2))
                    enddo
                enddo
            enddo
        enddo
        previous = 1
        !$ previous = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        call volpft_symsrch_init(vol, pgrp, HP, lp)
        if( l_serial )then
            call volpft_srch4symaxis(symaxis)
            eul_serial = symaxis%get_euler()
        endif
        !$ call omp_set_num_threads(4)
        call volpft_srch4symaxis(symaxis)
        eul_team = symaxis%get_euler()
        !$ call omp_set_num_threads(previous)
        if( l_serial )then
            call assert_true(all(eul_serial == eul_team), pgrp//': a team of four finds the frame one thread finds')
        endif
        found = symaxis%get_mat()
        ! the frame's sense is a convention of the search: one of the two has to carry the blobs onto each other
        disp = min(frame_displacement(found), frame_displacement(transpose(found)))
        call assert_real(0., disp, MAXDISP, pgrp//': the group in the found frame carries each blob onto a blob')
        call volpft_symsrch_kill
        call vol%kill_expanded
        call vol%kill
        call symobj%kill
        call o%kill
        call symaxis%kill
        deallocate(vol, pos, ops)

    contains

        ! the largest distance, over the operations and the blobs, from a moved blob to the nearest blob
        real function frame_displacement( rmat ) result( dmax )
            real, intent(in) :: rmat(3,3)
            real    :: moved(3), dmin
            integer :: iop, ip, jp
            dmax = 0.
            do iop = 1, nops
                do ip = 1, npos
                    moved = matmul(transpose(rmat), matmul(ops(:,:,iop), matmul(rmat, pos(:,ip))))
                    dmin  = huge(dmin)
                    do jp = 1, npos
                        dmin = min(dmin, sqrt(sum((moved - pos(:,jp))**2)))
                    enddo
                    dmax = max(dmax, dmin)
                enddo
            enddo
        end function frame_displacement

    end subroutine test_refined_frame

end submodule simple_volpft_symsrch_tester
