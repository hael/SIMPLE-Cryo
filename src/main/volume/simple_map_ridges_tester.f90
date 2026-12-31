!@descr: unit tests of the ridge skeleton of density maps (simple_map_ridges)
! Analytic maps with known ridges: a point, a line along x and a plane. The expected counts follow from
! the number of the 13 neighbour directions that leave each feature.
module simple_map_ridges_tester
use omp_lib,           only: omp_get_max_threads, omp_set_num_threads
use simple_map_ridges, only: map_ridges, NRIDGE_DIRS
use simple_test_utils, only: assert_true, assert_int
implicit none
private
public :: run_all_map_ridges_tests

integer, parameter :: BOX = 9, MID = 5

contains

    subroutine run_all_map_ridges_tests()
        write(*,'(A)') '**** running all map ridge tests ****'
        call test_point_line_plane()
        call test_level_and_border()
        call test_threads_agree()
    end subroutine run_all_map_ridges_tests

    subroutine test_point_line_plane()
        real :: rmat(BOX,BOX,BOX), scores(BOX,BOX,BOX)
        write(*,'(A)') 'test_point_line_plane'
        rmat              = 0.
        rmat(MID,MID,MID) = 1.
        call map_ridges(rmat, scores)
        call assert_int(NRIDGE_DIRS, nint(scores(MID,MID,MID)), 'an isolated peak is a maximum in all directions')
        call assert_int(1, count(scores > 0.), 'only the peak scores')
        rmat            = 0.
        rmat(:,MID,MID) = 1.
        call map_ridges(rmat, scores)
        call assert_int(NRIDGE_DIRS - 1, nint(scores(MID,MID,MID)), 'a line voxel misses the direction of the line')
        rmat          = 0.
        rmat(:,:,MID) = 1.
        call map_ridges(rmat, scores)
        ! x, y and the two xy diagonals stay in the plane
        call assert_int(NRIDGE_DIRS - 4, nint(scores(MID,MID,MID)), 'a plane voxel misses the in-plane directions')
    end subroutine test_point_line_plane

    subroutine test_level_and_border()
        real :: rmat(BOX,BOX,BOX), scores(BOX,BOX,BOX)
        write(*,'(A)') 'test_level_and_border'
        rmat              = 0.
        rmat(MID,MID,MID) = 1.
        rmat(1,MID,MID)   = 5.
        call map_ridges(rmat, scores, level=0.5)
        call assert_int(NRIDGE_DIRS, nint(scores(MID,MID,MID)), 'a peak above the level is kept')
        call assert_true(scores(1,MID,MID) <= 0., 'a border voxel scores zero')
        call map_ridges(rmat, scores, level=2.)
        call assert_int(0, count(scores > 0.), 'nothing below the level scores')
    end subroutine test_level_and_border

    subroutine test_threads_agree()
        integer, parameter   :: N = 24
        real,    allocatable :: rmat(:,:,:), serial(:,:,:), threaded(:,:,:)
        integer :: i, j, k, nthr_saved
        write(*,'(A)') 'test_threads_agree'
        allocate(rmat(N,N,N), serial(N,N,N), threaded(N,N,N))
        do k = 1, N
            do j = 1, N
                do i = 1, N
                    rmat(i,j,k) = sin(0.7*real(i)) * cos(1.1*real(j)) + sin(0.5*real(k) + 0.2*real(i))
                end do
            end do
        end do
        nthr_saved = omp_get_max_threads()
        call omp_set_num_threads(1)
        call map_ridges(rmat, serial)
        call omp_set_num_threads(4)
        call map_ridges(rmat, threaded)
        call omp_set_num_threads(nthr_saved)
        call assert_true(count(serial > 0.) > 0, 'the wave map has ridges')
        call assert_int(0, count(nint(serial) /= nint(threaded)), 'threaded and serial scores agree')
    end subroutine test_threads_agree

end module simple_map_ridges_tester
