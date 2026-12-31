!@descr: unit tests of simple_math: the float32 exponential against double exp and compensated sums against closed forms; the sizes of a movie's frames
! Over a million arguments drawn uniformly on [0, 80) and the edges of the range reduction, the array exponential is
! held to a fixed bound of units in the last place of the double exp of the same argument (not calibrated), exactly 1
! at 0 and exactly 0 from 80 on.
module simple_math_tester
use simple_test_utils
use simple_defs,        only: dp
use simple_math,        only: exp_neg_array, sum_compensated, cumsum_compensated, nsum_blocks, sum_block_range
use simple_magic_boxes, only: find_larger_efficient_size, scaled_frame_sizes
implicit none
private
public :: run_all_math_tests

contains

    subroutine run_all_math_tests()
        write(*,'(A)') '**** running all math tests ****'
        call test_exp_neg_array()
        call test_compensated_sums()
        call test_sum_blocks()
        call test_frame_sizes()
    end subroutine run_all_math_tests

    ! The efficient size at or above a size against the sorted products of 2, 3, 5 and 7 made here; then the sizes
    ! of an axis for seven detectors at their scales, each padded and not, against values computed by hand
    subroutine test_frame_sizes()
        integer, parameter :: TOP = 13000, NCASES = 12
        ! a detector's side, the sampling of its movie and the sampling asked for
        integer, parameter :: NATIVE(NCASES) = [3710, 3838, 11520, 8184, 4096, 1240, 1200, 5760, 4092, 7420, 7676, 362]
        real,    parameter :: SMPD(NCASES)   = [0.885, 0.885, 0.405, 0.405, 0.732, 1.5, 1.5, 0.83, 0.83, 0.5, 0.5, 0.72]
        real,    parameter :: ASKED(NCASES)  = [1.3, 1.3, 1.3, 1.3, 1.3, 1.5, 1.5, 1.3, 1.3, 1.3, 1.3, 1.]
        ! padded to an efficient size: the padded, output, work and micrograph sizes
        integer, parameter :: PADDED(NCASES) = [3750, 3840, 11520, 8192, 4096, 1250, 1200, 5760, 4096, 7500, 7680, 378]
        integer, parameter :: OUT(NCASES)    = [2552, 2614, 3588, 2552, 2306, 1250, 1200, 3678, 2616, 2884, 2954, 272]
        integer, parameter :: WORK(NCASES)   = [2560, 2646, 3600, 2560, 2352, 1250, 1200, 3750, 2646, 2916, 3000, 280]
        integer, parameter :: MIC(NCASES)    = [2524, 2612, 3588, 2548, 2306, 1240, 1200, 3678, 2612, 2852, 2952, 260]
        ! not padded: the output size, which is the micrograph's, and the work size
        integer, parameter :: OUT_BARE(NCASES)  = [2526, 2612, 3588, 2550, 2306, 1240, 1200, 3678, 2612, 2854, 2952, 260]
        integer, parameter :: WORK_BARE(NCASES) = [2560, 2646, 3600, 2560, 2352, 1240, 1200, 3750, 2646, 2880, 3000, 270]
        logical :: efficient(TOP)
        integer :: found(3), i2, i3, i5, i7, n, next, icase
        write(*,'(A)') 'test_frame_sizes'
        efficient = .false.
        i2 = 2
        do while( i2 <= TOP )
            i3 = i2
            do while( i3 <= TOP )
                i5 = i3
                do while( i5 <= TOP )
                    i7 = i5
                    do while( i7 <= TOP )
                        efficient(i7) = .true.
                        i7 = 7*i7
                    end do
                    i5 = 5*i5
                end do
                i3 = 3*i3
            end do
            i2 = 2*i2
        end do
        next = TOP
        do while( .not. efficient(next) )
            next = next - 1
        end do
        do n = next,1,-1
            if( efficient(n) ) next = n
            if( find_larger_efficient_size(n) /= next )then
                call assert_int(next, find_larger_efficient_size(n), 'the smallest even product of 2, 3, 5 and 7 at or above a size')
                exit
            endif
        end do
        call assert_int(1, n + 1, 'every size up to 12 960 has its efficient size')
        call assert_true(all(find_larger_efficient_size([3710, 3838, 8184, 4096, 1240, 2526, 2612, 2306, 2550, 1]) == &
            &[3750, 3840, 8192, 4096, 1250, 2560, 2646, 2352, 2560, 2]), 'the gallery''s sizes have the efficient sizes worked out by hand')
        do icase = 1,NCASES
            call assert_int(PADDED(icase), find_larger_efficient_size(NATIVE(icase)), 'a detector''s side is padded to its efficient size')
            call scaled_frame_sizes(NATIVE(icase), PADDED(icase), SMPD(icase)/ASKED(icase), found(1), found(2), found(3))
            call assert_true(all(found == [OUT(icase), WORK(icase), MIC(icase)]), 'the output, work and micrograph sizes of a padded side')
            call scaled_frame_sizes(NATIVE(icase), NATIVE(icase), SMPD(icase)/ASKED(icase), found(1), found(2), found(3))
            call assert_true(all(found == [OUT_BARE(icase), WORK_BARE(icase), OUT_BARE(icase)]), 'and of a side that is not padded')
            ! the landing: the asked sampling within a pixel of the output, an efficient work size between, the native share
            call scaled_frame_sizes(NATIVE(icase), PADDED(icase), SMPD(icase)/ASKED(icase), found(1), found(2), found(3))
            call assert_true(abs(real(found(1)) - real(PADDED(icase))*SMPD(icase)/ASKED(icase)) <= 1. .and. found(2) >= found(1) .and. &
                &found(2) <= PADDED(icase) .and. efficient(found(2)) .and. mod(found(3),2) == 0 .and. &
                &found(3)*PADDED(icase) <= NATIVE(icase)*found(1) .and. (found(3)+2)*PADDED(icase) > NATIVE(icase)*found(1), &
                &'the sizes land as their rule says')
        end do
    end subroutine test_frame_sizes

    ! The blocks of a sum cover its elements once, in order, with the same bounds for any count of elements
    ! above them: only the last block is short, and no elements make no block.
    subroutine test_sum_blocks()
        integer :: counts(7), icount, iblock, lo, hi, next, first_hi
        write(*,'(A)') 'test_sum_blocks'
        call sum_block_range(1, 100000, lo, first_hi)
        counts = [0, 1, first_hi - 1, first_hi, first_hi + 1, 53596, 32 * first_hi]
        do icount = 1,size(counts)
            next = 1
            do iblock = 1,nsum_blocks(counts(icount))
                call sum_block_range(iblock, counts(icount), lo, hi)
                call assert_true(lo == next .and. hi >= lo .and. hi <= counts(icount), 'sum blocks: consecutive and inside')
                if( iblock < nsum_blocks(counts(icount)) )then
                    call assert_true(hi - lo + 1 == first_hi, 'sum blocks: every block but the last has the fixed size')
                endif
                next = hi + 1
            enddo
            call assert_true(next == counts(icount) + 1, 'sum blocks: every element is in one block')
        enddo
        call assert_true(nsum_blocks(0) == 0 .and. nsum_blocks(1) == 1, 'sum blocks: none for no element, one for one')
    end subroutine test_sum_blocks

    ! Exact binary terms expose lost increments and pin the prefixes without using the reduction as its oracle.
    subroutine test_compensated_sums()
        integer, parameter :: N = 4097
        real     :: x(N), prefix(N), empty(0), total
        real(dp) :: expected(N)
        integer  :: i
        write(*,'(A)') 'test_compensated_sums'
        x = 2.**(-24)
        x(1) = 1.
        do i = 1,N
            expected(i) = 1.d0 + real(i-1,dp)*2.d0**(-24)
        enddo
        total = sum_compensated(x)
        call cumsum_compensated(x, prefix)
        call assert_true(total == real(expected(N)), 'float32 compensation retains small positive increments')
        call assert_true(all(prefix == real(expected)), 'each compensated prefix is the rounded closed-form sum')
        call assert_true(prefix(N) == total, 'the final prefix and total agree exactly')
        x(2:) = -x(2:)
        call assert_true(sum_compensated(x) == real(1.d0-real(N-1,dp)*2.d0**(-24)), &
            &'compensation retains small negative increments')
        call assert_true(sum_compensated(empty) == 0., 'the empty compensated total is zero')
    end subroutine test_compensated_sums

    ! exp_neg_array over NARGS arguments uniform on [0, 80) and the reduction's edges against the double exp of the
    ! same argument: within EXP_ULP_BOUND units in the last place, exactly 1 at 0, positive below 80, 0 from 80 on
    subroutine test_exp_neg_array()
        integer, parameter   :: NARGS = 1000000, NEDGE = 10
        real,    parameter   :: EXP_ULP_BOUND = 2.
        real,    allocatable :: x(:), y(:)
        real(dp) :: ref, emax
        real     :: xcut(4), ycut(4)
        integer  :: i
        write(*,'(A)') 'test_exp_neg_array'
        call set_fixed_seed(20261129)
        allocate(x(NARGS), y(NARGS))
        call random_number(x)
        x = 80. * x
        ! 0, the smallest arguments, both sides of the reduction's half step and of a step, the top of the range
        x(1:NEDGE) = [0., tiny(1.), 1.e-30, 0.3465735, 0.3465736, 0.6931472, 1.0397208, 40., 79.9999, nearest(80., -1.)]
        call exp_neg_array(NARGS, x, y)
        emax = 0.d0
        do i = 1,NARGS
            ref  = exp(-real(x(i),dp))
            emax = max(emax, abs(real(y(i),dp) - ref) / real(spacing(real(ref)),dp))
        enddo
        write(*,'(A,I8,A,F6.3)') '  ', NARGS, ' arguments on [0, 80): largest error in units in the last place ', emax
        call assert_true(emax <= EXP_ULP_BOUND, 'the array exponential is the double exp within the bound')
        call assert_true(y(1) == 1., 'the array exponential of 0 is exactly 1')
        call assert_true(y(NEDGE) >= tiny(1.), 'below 80 the array exponential is a positive normal number')
        xcut = [80., 80.5, 1.e30, huge(1.)]
        call exp_neg_array(4, xcut, ycut)
        call assert_true(all(ycut == 0.), 'from 80 on the array exponential is exactly 0')
        deallocate(x, y)
    end subroutine test_exp_neg_array

end module simple_math_tester
