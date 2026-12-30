!@descr: unit tests for the tile spectrum of a micrograph (simple_motion_correct): the same bits for one thread and for forced teams
! The detector repair of the same module is tested with the movie that calls it (simple_movie_stack_tester).
submodule (simple_motion_correct) simple_motion_correct_tester
!$ use omp_lib,        only: omp_set_num_threads
use simple_test_utils, only: assert_true, set_fixed_seed
implicit none

contains

    module subroutine run_all_motion_correct_tests()
        write(*,'(A)') '**** running all micrograph spectrum tests ****'
        call test_tile_spectra_any_team()
    end subroutine run_all_motion_correct_tests

    ! The spectra of half-overlapping tiles are summed by rows of tiles: the sum and what is made of it must
    ! not depend on the team.
    subroutine test_tile_spectra_any_team()
        integer, parameter   :: LDIM_MIC(3) = [1024,768,1], BOX = 256
        real,    allocatable :: serial(:,:,:), found(:,:,:)
        type(image) :: mic, work, spec
        integer     :: team, nthr_saved
        write(*,'(A)') 'test_tile_spectra_any_team'
        call set_fixed_seed(20261230)
        call mic%new(LDIM_MIC, 1.3)
        call mic%gauran(0., 1.)
        nthr_saved = omp_get_max_threads()
        do team = 1,5,2
            !$ call omp_set_num_threads(team)
            call work%copy(mic)
            call motion_correct_mic2spec(work, BOX, 'sqrt', LP_PSPEC_BACKGR_SUBTR, spec)
            found = spec%get_rmat()
            if( team == 1 ) serial = found
            call assert_true(all(found == serial), 'the summed tile spectrum is the serial bits for a forced team')
        enddo
        !$ call omp_set_num_threads(nthr_saved)
        call assert_true(maxval(serial) > minval(serial), 'the spectrum is not constant')
        call work%kill
        call spec%kill
        call mic%kill
    end subroutine test_tile_spectra_any_team

end submodule simple_motion_correct_tester
