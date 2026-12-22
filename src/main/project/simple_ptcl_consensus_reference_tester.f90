!@descr: unit tests of the consensus reference file: round trip, moved data, refused images and files, a scored project, source rows
module simple_ptcl_consensus_reference_tester
use, intrinsic :: iso_fortran_env,   only: int64
use simple_test_utils,               only: assert_true, enter_fixture, leave_fixture, tests_failed
use simple_defs,                     only: dp
use simple_defs_consensus,           only: orientation_comparison, COMPARE_SCORED
use simple_string,                   only: string
use simple_oris,                     only: oris
use simple_sp_project,               only: sp_project
use simple_sym,                      only: sym
use simple_ptcl_consensus,           only: compare_orientations
use simple_ptcl_consensus_reference, only: write_consensus_reference, read_consensus_reference
use simple_ptcl_layout,              only: ptcl_image_digest
implicit none
public :: run_all_ptcl_consensus_reference_tests
private

! Two stacks of 21 and 20 images: an odd count and a second stack exercise the row-to-image map.
integer,          parameter :: N = 41, NSTK1 = 21
character(len=*), parameter :: FNAME = 'consensus_reference.txt', TRUNCATED = 'truncated.txt'
character(len=*), parameter :: COPY_FNAME = 'copy_reference.txt'
! Writing to 1e-4 degree and single precision near 360 degrees (spacing 3e-5) move each Euler angle by under
! 8e-5 degree: a matrix element by under 3 x 1.4e-6 and the full rotation by under 2.4e-4 degree. Shifts: 1e-3 pixel.
real(dp),         parameter :: MAT_TOL = 5.e-6_dp, SHIFT_TOL = 6.e-4_dp, ANGLE_TOL = 3.e-4_dp

contains

    subroutine run_all_ptcl_consensus_reference_tests()
        class(sp_project), allocatable :: proj
        type(string) :: cwd, root
        integer      :: nfail
        write(*,'(A)') '**** running all consensus reference tests ****'
        nfail = tests_failed
        call enter_fixture('ptcl_consensus_reference', cwd, root)
        allocate(proj)
        call make_project(proj)
        call write_consensus_reference(FNAME, proj, proj%os_ptcl3D, proj%os_ptcl3D%get_all_asint('state'), &
            &supported_rows(), 'd2', 'joint', 3)
        call test_round_trip(proj)
        call test_moved_data(proj)
        call test_refusals(proj)
        call test_truncated_file(proj)
        call test_scored_project(proj)
        call test_source_rows(proj)
        call proj%kill
        call leave_fixture(cwd, root, nfail)
    end subroutine run_all_ptcl_consensus_reference_tests

    ! every seventh row lacks a supported pose and every eleventh is excluded
    function supported_rows() result( supported )
        logical :: supported(N)
        integer :: i
        supported = [(mod(i,7) /= 0, i=1,N)]
    end function supported_rows

    subroutine make_project( proj )
        class(sp_project), intent(inout) :: proj
        integer :: i, k
        call proj%os_stk%new(2, is_ptcl=.false.)
        do k = 1,2
            call proj%os_stk%set(k, 'stk',        merge('/data/run1/stack_a.mrcs', '/data/run1/stack_b.mrcs', k == 1))
            call proj%os_stk%set(k, 'smpd',       1.25)
            call proj%os_stk%set(k, 'box',        64)
            call proj%os_stk%set(k, 'fromp',      merge(1, NSTK1+1, k == 1))
            call proj%os_stk%set(k, 'top',        merge(NSTK1, N, k == 1))
            call proj%os_stk%set(k, 'nptcls',     merge(NSTK1, N-NSTK1, k == 1))
            call proj%os_stk%set(k, 'nptcls_stk', merge(NSTK1, N-NSTK1, k == 1))
            call proj%os_stk%set_state(k, 1)
        enddo
        call proj%os_ptcl3D%new(N, is_ptcl=.true.)
        do i = 1,N
            associate( os => proj%os_ptcl3D )
                call os%set_stkind(i, merge(1, 2, i <= NSTK1))
                call os%set(i, 'indstk', merge(i, i-NSTK1, i <= NSTK1))
                call os%set(i, 'eo', mod(i,2))
                call os%set(i, 'updatecnt', 1)
                call os%set_state(i, merge(0, merge(1, 2, 2*i <= N), mod(i,11) == 0))
                call os%set_euler(i, real([mod(53*i,360), mod(43*i,173), mod(113*i,360)]) + 0.123456)
                call os%set_shift(i, [0.25*i - 3.1234, 1.98765 - 0.1*i])
            end associate
        enddo
    end subroutine make_project

    ! the file gives back each supported row's state, half and pose and excludes every other row
    subroutine test_round_trip( proj )
        class(sp_project), intent(inout) :: proj
        type(oris)         :: reference
        character(len=256) :: msg
        character(len=32)  :: pgrp
        logical            :: supported(N), listed, labels_ok, poses_ok, excluded_ok
        integer            :: i
        write(*,'(A)') 'test_round_trip'
        supported = supported_rows()
        call read_consensus_reference(string(FNAME), proj, reference, pgrp, msg)
        call assert_true(len_trim(msg) == 0, 'the written reference reads back '//trim(msg))
        if( len_trim(msg) /= 0 ) return
        call assert_true(trim(pgrp) == 'd2', 'the point group is kept')
        labels_ok   = .true.
        poses_ok    = .true.
        excluded_ok = .true.
        do i = 1,N
            listed = proj%os_ptcl3D%get_state(i) > 0
            if( listed ) listed = supported(i)
            if( listed )then
                labels_ok = labels_ok .and. reference%get_state(i) == proj%os_ptcl3D%get_state(i)
                labels_ok = labels_ok .and. reference%get_int(i,'eo') == mod(i,2)
                labels_ok = labels_ok .and. reference%get_int(i,'updatecnt') == 1
                poses_ok  = poses_ok  .and. maxval(abs(real(reference%get_mat(i),dp) - &
                    &real(proj%os_ptcl3D%get_mat(i),dp))) < MAT_TOL
                poses_ok  = poses_ok  .and. maxval(abs(real(reference%get_2Dshift(i) - &
                    &proj%os_ptcl3D%get_2Dshift(i),dp))) < SHIFT_TOL
            else
                excluded_ok = excluded_ok .and. reference%get_state(i) == 0
            endif
        enddo
        call assert_true(labels_ok,   'a supported row keeps its state and half and counts as updated')
        call assert_true(poses_ok,    'a supported row keeps its rotation and shift to the written precision')
        call assert_true(excluded_ok, 'excluded rows and rows without a supported pose are outside the reference')
        call assert_true(reference%get_int(NSTK1+2,'stkind') == 2 .and. reference%get_int(NSTK1+2,'indstk') == 2, &
            &'reference rows name the images of the project')
        call reference%kill
    end subroutine test_round_trip

    ! a copied project whose stacks live in another directory still holds the same images
    subroutine test_moved_data( proj )
        class(sp_project), intent(inout) :: proj
        type(oris)         :: reference
        character(len=256) :: msg
        character(len=32)  :: pgrp
        write(*,'(A)') 'test_moved_data'
        call proj%os_stk%set(1, 'stk', '../elsewhere/stack_a.mrcs')
        call proj%os_stk%set(2, 'stk', 'stack_b.mrcs')
        call read_consensus_reference(string(FNAME), proj, reference, pgrp, msg)
        call assert_true(len_trim(msg) == 0, 'the stack directory does not name the images '//trim(msg))
        call proj%os_stk%set(1, 'stk', '/data/run1/stack_a.mrcs')
        call proj%os_stk%set(2, 'stk', '/data/run1/stack_b.mrcs')
        call reference%kill
    end subroutine test_moved_data

    ! each planted difference in the images or the sampling is refused, and accepted again once removed
    subroutine test_refusals( proj )
        class(sp_project), intent(inout) :: proj
        write(*,'(A)') 'test_refusals'
        call proj%os_stk%set(2, 'stk', '/data/run1/stack_c.mrcs')
        call assert_refused('another stack file')
        call proj%os_stk%set(2, 'stk', '/data/run1/stack_b.mrcs')
        call assert_accepted('the stack file restored')
        call proj%os_ptcl3D%set(3, 'indstk', 4)
        call proj%os_ptcl3D%set(4, 'indstk', 3)
        call assert_refused('two images exchanged')
        call proj%os_ptcl3D%set(3, 'indstk', 3)
        call proj%os_ptcl3D%set(4, 'indstk', 4)
        call assert_accepted('the image order restored')
        call proj%os_stk%set(1, 'smpd', 1.3)
        call proj%os_stk%set(2, 'smpd', 1.3)
        call assert_refused('another sampling')
        call proj%os_stk%set(1, 'smpd', 1.25)
        call proj%os_stk%set(2, 'smpd', 1.25)
        call assert_accepted('the sampling restored')
    contains

        subroutine assert_refused( plant )
            character(len=*), intent(in) :: plant
            type(oris)         :: reference
            character(len=256) :: msg
            character(len=32)  :: pgrp
            call read_consensus_reference(string(FNAME), proj, reference, pgrp, msg)
            call assert_true(len_trim(msg) > 0, trim(plant)//' is refused')
            call reference%kill
        end subroutine assert_refused

        subroutine assert_accepted( what )
            character(len=*), intent(in) :: what
            type(oris)         :: reference
            character(len=256) :: msg
            character(len=32)  :: pgrp
            call read_consensus_reference(string(FNAME), proj, reference, pgrp, msg)
            call assert_true(len_trim(msg) == 0, trim(what)//': accepted again '//trim(msg))
            call reference%kill
        end subroutine assert_accepted

    end subroutine test_refusals

    ! a file that lost its last row disagrees with its own header
    subroutine test_truncated_file( proj )
        class(sp_project), intent(inout) :: proj
        character(len=512), allocatable :: lines(:)
        type(oris)         :: reference
        character(len=256) :: msg
        character(len=32)  :: pgrp
        integer            :: u, ios, nlines, i
        write(*,'(A)') 'test_truncated_file'
        allocate(lines(2*N))
        open(newunit=u, file=FNAME, status='old', action='read')
        nlines = 0
        do
            read(u,'(a)',iostat=ios) lines(nlines+1)
            if( ios /= 0 ) exit
            nlines = nlines + 1
        enddo
        close(u)
        open(newunit=u, file=TRUNCATED, status='replace', action='write')
        do i = 1,nlines-1
            write(u,'(a)') trim(lines(i))
        enddo
        close(u)
        call read_consensus_reference(string(TRUNCATED), proj, reference, pgrp, msg)
        call assert_true(index(msg, 'header') > 0, 'a truncated reference is refused')
        call reference%kill
    end subroutine test_truncated_file

    ! the project the reference was written from agrees with it on every supported row
    subroutine test_scored_project( proj )
        class(sp_project), intent(inout) :: proj
        type(oris)                   :: reference
        type(orientation_comparison) :: result
        type(sym)                    :: group
        character(len=256)           :: msg
        character(len=32)            :: pgrp
        integer                      :: nref
        write(*,'(A)') 'test_scored_project'
        call read_consensus_reference(string(FNAME), proj, reference, pgrp, msg)
        call assert_true(len_trim(msg) == 0, 'read the reference to score '//trim(msg))
        if( len_trim(msg) /= 0 ) return
        call group%new(trim(pgrp))
        call compare_orientations(reference, proj%os_ptcl3D, group, result, msg)
        call assert_true(len_trim(msg) == 0, 'score the source project '//trim(msg))
        if( len_trim(msg) == 0 )then
            nref = count(proj%os_ptcl3D%get_all_asint('state') > 0 .and. supported_rows())
            call assert_true(count(result%outcome == COMPARE_SCORED) == nref .and. result%summary%n == nref, &
                &'every supported row is scored')
            call assert_true(all(result%state_map == [1,2]) .and. all(result%frames%hand == 0), &
                &'the source project needs no relabelling or mirror')
            call assert_true(result%summary%maximum < ANGLE_TOL, 'the source project agrees to the written precision')
        endif
        call group%kill
        call reference%kill
    end subroutine test_scored_project

    ! A copy of the selected rows (every fifth deselected) in one new stack, its reference written with the digest of
    ! the source's selected rows: it binds the copy and the source, whose selected rows it fills in order, and
    ! refuses a source with another selection of as many rows
    subroutine test_source_rows( proj )
        class(sp_project), intent(inout) :: proj
        class(sp_project), allocatable :: copy
        integer,           allocatable :: rows(:)
        logical,           allocatable :: supported(:)
        type(oris)         :: reference
        character(len=256) :: msg
        character(len=32)  :: pgrp
        logical            :: listed, mapped_ok, excluded_ok
        integer            :: i, k, nsel
        write(*,'(A)') 'test_source_rows'
        call assert_true(ptcl_image_digest(proj, proj%os_ptcl3D, [(i,i=1,N)]) == ptcl_image_digest(proj, proj%os_ptcl3D), &
            &'the image digest of every row in order is that of the field')
        call proj%os_ptcl2D%new(N, is_ptcl=.true.)
        do i = 1,N
            call proj%os_ptcl2D%set_state(i, merge(0, 1, mod(i,5) == 0))
        enddo
        allocate(rows, source=pack([(i,i=1,N)], proj%os_ptcl2D%get_all_asint('state') > 0))
        nsel      = size(rows)
        supported = supported_rows()
        allocate(copy)
        call copy%os_stk%new(1, is_ptcl=.false.)
        call copy%os_stk%set(1, 'stk',        'particles.mrcs')
        call copy%os_stk%set(1, 'smpd',       1.25)
        call copy%os_stk%set(1, 'box',        64)
        call copy%os_stk%set(1, 'fromp',      1)
        call copy%os_stk%set(1, 'top',        nsel)
        call copy%os_stk%set(1, 'nptcls',     nsel)
        call copy%os_stk%set(1, 'nptcls_stk', nsel)
        call copy%os_stk%set_state(1, 1)
        call copy%os_ptcl3D%new(nsel, is_ptcl=.true.)
        do k = 1,nsel
            call copy%os_ptcl3D%transfer_ori(k, proj%os_ptcl3D, rows(k))
            call copy%os_ptcl3D%set_stkind(k, 1)
            call copy%os_ptcl3D%set(k, 'indstk', k)
        enddo
        call write_consensus_reference(COPY_FNAME, copy, copy%os_ptcl3D, copy%os_ptcl3D%get_all_asint('state'), &
            &supported(rows), 'd2', 'joint', 3, ptcl_image_digest(proj, proj%os_ptcl3D, rows))
        call read_consensus_reference(string(COPY_FNAME), copy, reference, pgrp, msg)
        call assert_true(len_trim(msg) == 0, 'the reference binds the copy it was written for '//trim(msg))
        call reference%kill
        call read_consensus_reference(string(COPY_FNAME), proj, reference, pgrp, msg)
        call assert_true(len_trim(msg) == 0, 'the reference binds the source of the copy '//trim(msg))
        if( len_trim(msg) == 0 )then
            mapped_ok   = .true.
            excluded_ok = .true.
            do i = 1,N
                listed = proj%os_ptcl2D%get_state(i) > 0
                if( listed ) listed = proj%os_ptcl3D%get_state(i) > 0
                if( listed ) listed = supported(i)
                if( listed )then
                    if( reference%get_state(i) /= proj%os_ptcl3D%get_state(i) ) mapped_ok = .false.
                    if( maxval(abs(real(reference%get_mat(i),dp) - real(proj%os_ptcl3D%get_mat(i),dp))) >= MAT_TOL ) &
                        &mapped_ok = .false.
                else
                    if( reference%get_state(i) /= 0 ) excluded_ok = .false.
                endif
            enddo
            call assert_true(mapped_ok,   'each pose of the copy lands on the source row it was copied from')
            call assert_true(excluded_ok, 'deselected source rows are outside the reference')
        endif
        call reference%kill
        ! as many selected rows, but not the same: only the images tell
        call proj%os_ptcl2D%set_state(2, 0)
        call proj%os_ptcl2D%set_state(5, 1)
        call read_consensus_reference(string(COPY_FNAME), proj, reference, pgrp, msg)
        call assert_true(index(msg, 'neither') > 0, 'a source with another selection of as many rows is refused')
        call reference%kill
        call proj%os_ptcl2D%kill
        call copy%kill
    end subroutine test_source_rows

end module simple_ptcl_consensus_reference_tester
