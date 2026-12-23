!@descr: unit tests of the PCG master's state (rec3D_master): an assembly never started, and a state half's full population
! The counts expected of the twelve rows below are written out by hand beside them, not taken from the code.
submodule (simple_rec3D_master) simple_rec3D_master_tester
use simple_oris,       only: oris
use simple_test_utils, only: assert_false, assert_int, assert_double
implicit none

integer, parameter :: NROWS = 12, NSTATES = 2
! one row a particle: its state (0: excluded), its half, how often it was updated and the sample that drew it last
integer, parameter :: ROW_STATE(NROWS)     = [1, 1, 2, 1, 0, 2, 1, 1, 2, 2, 1, 2]
integer, parameter :: ROW_EO(NROWS)        = [0, 1, 0, 0, 0, 1, 1, 0, 0, 1, 1, 0]
integer, parameter :: ROW_UPDATES(NROWS)   = [1, 0, 3, 2, 1, 1, 1, 1, 0, 2, 4, 1]
integer, parameter :: ROW_SAMPLED(NROWS)   = [2, 0, 2, 1, 2, 2, 2, 0, 0, 1, 2, 1]
! (half, state), counted by hand. Updated rows alone: state 1 even 1, 4, 8; odd 7, 11; state 2 even 3, 12; odd 6, 10
integer, parameter :: N_UPDATED(2,NSTATES) = reshape([3, 2, 2, 2], [2,NSTATES])
! every row: state 1 even 1, 4, 8; odd 2, 7, 11; state 2 even 3, 9, 12; odd 6, 10
integer, parameter :: N_ALL(2,NSTATES)     = reshape([3, 3, 3, 2], [2,NSTATES])
! rows of the latest sample (2) updated once: state 1 rows 1 and 7; state 2 row 6
integer, parameter :: N_FIRST(NSTATES)     = [2, 1]

contains

    module subroutine run_all_rec3D_master_tests()
        write(*,'(A)') '**** running all PCG master tests ****'
        call test_never_started()
        call test_full_population()
    end subroutine run_all_rec3D_master_tests

    ! an assembly that was never started holds nothing, and its kill, twice, leaves it so
    subroutine test_never_started()
        class(rec3D_master), allocatable, target :: master
        integer :: i
        write(*,'(A)') 'test_never_started'
        allocate(master)
        call assert_false(master%l_live, 'an assembly not started holds no device and no products')
        do i = 1, 2
            call master%kill
            call assert_false(master%l_live, 'kill leaves an assembly that was not started as it was')
            call assert_false(associated(master%params) .or. associated(master%build) .or. associated(master%cline), &
                &'kill lets the caller''s params, build and cline go')
            call assert_false(associated(master%trail_store) .or. associated(master%gpu_pass), &
                &'kill lets the run''s chain and the pass go')
            call assert_false(allocated(master%even_job%recop) .or. allocated(master%odd_job%recop), &
                &'kill leaves no half operator')
        enddo
        deallocate(master)
    end subroutine test_never_started

    ! The full population of a state half is its rows of that state and half, the updated ones alone once any row
    ! was updated, each at mass one under hard labels; the first-time rows are those of the latest sample updated once
    subroutine test_full_population()
        class(rec3D_master), allocatable, target :: master
        class(parameters),   allocatable, target :: params
        class(builder),      allocatable, target :: build
        type(oris),          target              :: field
        real(dp) :: mass
        integer  :: i, state, eo, n
        write(*,'(A)') 'test_full_population'
        call field%new(NROWS, .true.)
        do i = 1, NROWS
            call field%set_state(i, ROW_STATE(i))
            call field%set(i, 'eo',        ROW_EO(i))
            call field%set(i, 'updatecnt', ROW_UPDATES(i))
            call field%set(i, 'sampled',   ROW_SAMPLED(i))
        enddo
        allocate(master, params, build)
        params%fromp   = 1
        params%top     = NROWS
        params%nstates = NSTATES
        build%spproj_field => field
        select type( params )
            type is( parameters )
                master%params => params
        end select
        select type( build )
            type is( builder )
                master%build => build
        end select
        master%l_weighted = .false.
        do state = 1, NSTATES
            do eo = 0, 1
                master%l_has_updates = .true.
                call master%full_state_half(state, eo, n, mass)
                call assert_int(N_UPDATED(eo+1,state), n, 'the updated rows of the state and half are its full population')
                call assert_double(real(N_UPDATED(eo+1,state),dp), mass, 'a row has mass one under hard labels')
                call assert_int(N_UPDATED(eo+1,state), master%count_full_state_half(state, eo), &
                    &'the contributors'' count is the full population''s')
                master%l_has_updates = .false.
                call master%full_state_half(state, eo, n, mass)
                call assert_int(N_ALL(eo+1,state), n, 'before any update every row of the state and half counts')
            enddo
            call assert_int(N_FIRST(state), master%count_first_time(state), &
                &'the first-time rows are those of the latest sample that were updated once')
        enddo
        call master%kill
        call assert_false(associated(master%params) .or. associated(master%build), 'kill lets a borrowed field go')
        call assert_int(NROWS, field%get_noris(), 'kill leaves the caller''s field whole')
        call field%kill
        deallocate(master, params, build)
    end subroutine test_full_population

end submodule simple_rec3D_master_tester
