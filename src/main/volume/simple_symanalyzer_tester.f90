!@descr: tests of the symmetry analyser: the agreement of a map with its symmetry mates
submodule (simple_symanalyzer) simple_symanalyzer_tester
use simple_test_utils, only: assert_real
implicit none

contains

    module subroutine run_all_symanalyzer_tests()
        write(*,'(A)') '**** running all symmetry analyser tests ****'
        call test_symmetry_mate_corrs()
    end subroutine run_all_symanalyzer_tests

    ! Hand-made shells: a symmetric shell correlates fully with its average; a shell whose mates are unrelated keeps
    ! only its own share, 1/n of the power; and with half of the power symmetric the mates correlate by a half
    subroutine test_symmetry_mate_corrs()
        real, parameter :: TOL = 1.e-6
        real :: mates(3)
        write(*,'(A)') 'test_symmetry_mate_corrs'
        mates = symmetry_mate_corrs([1., 0.5, sqrt(0.625)], 4)
        call assert_real(1.,  mates(1), TOL, 'd2: a symmetric shell agrees fully with its mates')
        call assert_real(0.,  mates(2), TOL, 'd2: a shell with unrelated mates does not agree with them')
        call assert_real(0.5, mates(3), TOL, 'd2: half of the power symmetric gives a mate FSC of a half')
        mates = symmetry_mate_corrs([1., sqrt(0.5), sqrt(0.75)], 2)
        call assert_real(1.,  mates(1), TOL, 'c2: a symmetric shell agrees fully with its mate')
        call assert_real(0.,  mates(2), TOL, 'c2: a shell with an unrelated mate does not agree with it')
        call assert_real(0.5, mates(3), TOL, 'c2: half of the power symmetric gives a mate FSC of a half')
    end subroutine test_symmetry_mate_corrs

end submodule simple_symanalyzer_tester
