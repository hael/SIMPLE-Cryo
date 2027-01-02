!@descr: prefix decisions, measured and rounded bin edges and extraction geometry
submodule (simple_segdiam_bin_picker) simple_segdiam_bin_picker_tester
use simple_test_utils, only: assert_int, assert_true
implicit none
contains

    module subroutine run_opening_picker_tests()
        class(segdiam_bin_picker), allocatable :: picker
        integer :: n
        allocate(picker)
        call picker%new()
        call picker%decide(n)
        call assert_int(0,n,'no diameter yet')
        picker%smpd = 1.
        allocate(picker%records(2))
        call record(1,[spread(80.,1,2400),spread(110.,1,220),spread(150.,1,2300)])
        call record(2,[real ::])
        call decide_count(4920,'first prefix accepts both bins')
        call record(2,spread(82.,1,300))
        call decide_count(2700,'next prefix loses the large bin')
        call record(1,[15.])
        call record(2,[real ::])
        call decide_count(0,'no diameter within the bin boundaries')
        call record(1,[80.,80.,80.,150.])
        call decide_count(4,'zero MAD keeps populated bins')
        call record(1,[80.,80.,81.,81.,99.,99.,99.])
        call decide_count(0,'the only populated mean is outside three robust deviations')
        call record(1,[100.04])
        call decide_count(0,'local decision above the edge and written pick on the edge')
        call assert_true(picker%accepted_bins(2),'measured diameter enters bin two')
        call record(1,[100.])
        call decide_count(1,'handed-over edge enters bin one twice')
        call assert_true(picker%accepted_bins(1),'rounded diameter enters bin one')
        call record(1,spread(80.,1,3000))
        picker%records(1)%centres(:,1) = 0
        call decide_count(2999,'the common box loses one edge window')
        call picker%kill()
        call picker%kill()

    contains

        subroutine record( i, diam )
            integer, intent(in) :: i
            real,    intent(in) :: diam(:)
            associate(r => picker%records(i))
                r%dims = [1024,1024,1]
                r%measured = diam - 2.*SMPD_SHRINK1
                r%written = diams_as_written(r%measured)
                r%centres = spread([512,512],2,size(diam))
            end associate
        end subroutine record

        subroutine decide_count( wanted, label )
            integer,          intent(in) :: wanted
            character(len=*), intent(in) :: label
            call picker%pool_diameters()
            call picker%decide(n)
            call assert_int(wanted,n,label)
        end subroutine decide_count

    end subroutine run_opening_picker_tests

end submodule simple_segdiam_bin_picker_tester
