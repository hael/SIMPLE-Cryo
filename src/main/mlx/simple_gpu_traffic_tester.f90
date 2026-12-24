!@descr: unit tests of the GPU traffic counters and of the GPU budget's arithmetic
module simple_gpu_traffic_tester
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_defs,                   only: GIB
use simple_gpu_budget,             only: gpu_budget, gpu_runtime_reserve, gpu_work_charge, gpu_cache_threshold, &
    &gpu_plan_bytes
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_REFS, GPU_SENT_PTCLS, GPU_FETCHED_DENSE, &
    &GPU_START_REFS
use simple_test_utils,             only: assert_true, assert_int
implicit none
private
public :: run_all_gpu_traffic_tests

contains

    subroutine run_all_gpu_traffic_tests()
        write(*,'(A)') '**** running all GPU traffic tests ****'
        call test_counters()
        call test_steps()
        call test_budget()
        call test_shared_card()
    end subroutine run_all_gpu_traffic_tests

    ! A step's record is what crossed between two readings of a pass's record: calls, bytes by kind and seconds are
    ! differences, the memory figures are not carried, and copies stay unknown until the pass has timed one; steps
    ! added up give the pass's totals back
    subroutine test_steps()
        type(gpu_traffic) :: pass, before, step1, step2, total
        write(*,'(A)') 'test_steps'
        call pass%new
        call pass%called(2)
        call pass%add_sent(GPU_SENT_REFS, 100_int64)
        call pass%add_wait(0.5_real64)
        before = pass
        step1  = pass%since(total)
        call assert_true(step1%calls() == 2_int64 .and. step1%total_sent() == 100_int64, 'against a new record a step is the pass so far')
        call assert_true(step1%copy_seconds() < 0._real64, 'a step of a pass without a timed copy has none')
        call pass%called(3)
        call pass%add_sent(GPU_SENT_PTCLS, 40_int64)
        call pass%add_fetched(GPU_FETCHED_DENSE, 12_int64)
        call pass%add_wait(0.25_real64)
        call pass%add_copies(0.125_real64)
        call pass%note_memory(700_int64, 300_int64)
        step2 = pass%since(before)
        call assert_true(step2%calls() == 3_int64, 'a step counts the calls since the earlier reading')
        call assert_true(step2%bytes_sent(GPU_SENT_REFS) == 0_int64 .and. step2%bytes_sent(GPU_SENT_PTCLS) == 40_int64, 'and the bytes sent by kind')
        call assert_true(step2%total_sent() == 40_int64 .and. step2%total_fetched() == 12_int64, 'the totals are over the kinds')
        call assert_true(pass%total_sent() == 140_int64, 'the pass''s total is untouched by a reading')
        call assert_true(abs(step2%wait_seconds() - 0.25_real64) < 1.e-12_real64, 'the wait is the step''s')
        call assert_true(abs(step2%copy_seconds() - 0.125_real64) < 1.e-12_real64, 'the first timed copy is the step''s whole')
        call assert_true(step2%peak_bytes() == -1_int64 .and. step2%active_bytes() == -1_int64, 'a step carries no memory figure')
        call total%absorb(step1)
        call assert_true(total%copy_seconds() < 0._real64, 'a sum of steps without a timed copy has none')
        call total%absorb(step2)
        call assert_true(total%calls() == pass%calls() .and. total%total_sent() == pass%total_sent() .and. &
            &total%total_fetched() == pass%total_fetched(), 'the steps add up to the pass')
        call assert_true(abs(total%wait_seconds() - pass%wait_seconds()) < 1.e-12_real64 .and. &
            &abs(total%copy_seconds() - pass%copy_seconds()) < 1.e-12_real64, 'in seconds too')
    end subroutine test_steps

    ! The budget's arithmetic on devices of 80, 16 and unknown bytes: the share is the device over the parts less
    ! the runtime's reserve (4 GiB of memory shared with the host, 1 GiB of a card's own), a tile is half of it
    ! between 1/16 and 1 GiB, and the cache's cap is what the tile and the resident bytes leave, never under 1/4 GiB
    subroutine test_budget()
        type(gpu_budget) :: b
        integer(int64)   :: card
        write(*,'(A)') 'test_budget'
        call b%new(80_int64 * GIB, 60_int64 * GIB, 4, .true.)
        call assert_true(b%share_bytes() == 16_int64 * GIB, 'the share: the device over the parts less the reserve')
        call assert_true(b%tile_bytes() == GIB, 'a tile is capped')
        call assert_true(b%work_bytes() == 4_int64 * GIB, 'a match''s work is capped higher')
        call assert_true(b%cache_bytes() == 15_int64 * GIB, 'the cache takes what the tile leaves')
        call assert_true(b%largest_buffer() == 60_int64 * GIB, 'the largest buffer is kept')
        call b%hold_resident(7_int64 * GIB)
        call assert_true(b%cache_bytes() == 8_int64 * GIB, 'resident bytes lower the cache''s cap')
        call b%hold_resident(20_int64 * GIB)
        call assert_true(b%cache_bytes() == GIB / 4_int64, 'never under its floor')
        call b%hold_resident(-27_int64 * GIB)
        call assert_true(b%cache_bytes() == 15_int64 * GIB, 'released bytes raise it again')
        call assert_true(b%resident_bytes() == 0_int64 .and. b%resident_top_bytes() == 27_int64 * GIB, 'the most held at once is remembered')
        call b%new(16_int64 * GIB, -1_int64, 4, .true.)
        call assert_true(b%share_bytes() == 0_int64, 'a share the reserve uses up is zero')
        call assert_true(b%resident_top_bytes() == 0_int64, 'a new budget has held nothing')
        call assert_true(b%tile_bytes() == GIB / 16_int64, 'and still gets the smallest tile')
        call b%new(16_int64 * GIB, -1_int64, 2, .true.)
        call assert_true(b%tile_bytes() == GIB, 'half a share above the cap is the cap')
        call b%new(9_int64 * GIB, -1_int64, 2, .true.)
        call assert_true(b%tile_bytes() == GIB / 4_int64, 'a small share gives half of itself')
        call assert_true(b%work_bytes() == GIB / 4_int64, 'to a match''s work too')
        call b%new(-1_int64, -1_int64, 3, .true.)
        call assert_true(b%share_bytes() == 0_int64 .and. b%tile_bytes() == GIB, 'a device that does not say its memory: the capped tile')
        call assert_true(b%work_bytes() == GIB, 'and a match''s work at the tile''s')
        ! a share of 20 GiB less its 1 GiB tile leaves 19 GiB of cache; a cap of 2 GiB holds, also after a resident hold
        call b%new(48_int64 * GIB, -1_int64, 2, .true.)
        call assert_true(b%cache_bytes() == 19_int64 * GIB, 'the cache takes the share''s remainder')
        call b%cap_cache(2_int64 * GIB)
        call assert_true(b%cache_bytes() == 2_int64 * GIB, 'a capped cache is the cap')
        call b%hold_resident(GIB)
        call assert_true(b%cache_bytes() == 2_int64 * GIB, 'the cap holds after a resident hold')
        ! fourteen parts on a card of 48 GiB: on its own memory each keeps a share above the work of a pass at a box
        ! of 100 (73,529,344 bytes); on memory shared with the host the larger reserve leaves none
        card = 48_int64 * GIB
        call b%new(card, -1_int64, 14, shares_host=.false.)
        call assert_true(b%share_bytes() == card / 14_int64 - GIB, 'a card of its own: the smaller reserve')
        call assert_true(b%work_bytes() == b%share_bytes() / 2_int64, 'half of that share is a match''s work')
        call assert_true(b%work_bytes() > 73529344_int64, 'which holds the pass')
        call b%new(card, -1_int64, 14, shares_host=.true.)
        call assert_true(b%share_bytes() == 0_int64, 'memory shared with the host: the larger reserve leaves no share')
        call assert_true(gpu_runtime_reserve(.true.) == 4_int64 * GIB .and. gpu_runtime_reserve(.false.) == GIB, &
            &'the reserves a plan counts with are the budget''s')
        call assert_true(gpu_work_charge(4_int64 * GIB - 1_int64) == 4_int64 * GIB - 1_int64, &
            &'a plan charges a match below the cap its own work')
        call assert_true(gpu_work_charge(9_int64 * GIB) == 4_int64 * GIB, 'and one above it the cap')
        call assert_true(gpu_cache_threshold(65536_int64,16385_int64) == 32768_int64,'round a last free up to two pages')
        call assert_true(gpu_cache_threshold(65536_int64,16384_int64) == 49152_int64,'aligned frees need no extra page')
        call assert_true(gpu_cache_threshold(16383_int64,1_int64) == 0,'no room for a whole page disables caching')
        call assert_true(gpu_cache_threshold(0_int64,huge(card)) == 0,'an exact fit cannot overflow the margin')
        call b%kill
    end subroutine test_budget

    ! A card of 48 GiB of which other processes hold 8: a layout divides the 40 free and the 2 this process gives back; a
    ! part keeps the share the plan gave it; and beside 5 GiB kept, a step of 2 GiB leaves a share of 8 one of cache
    subroutine test_shared_card()
        type(gpu_budget) :: b
        write(*,'(A)') 'test_shared_card'
        call assert_true(gpu_plan_bytes(48*GIB, 40*GIB, 2*GIB, .false.) == 42*GIB, 'a layout divides what is free and what comes back')
        call assert_true(gpu_plan_bytes(48*GIB, 47*GIB, 2*GIB, .false.) == 48*GIB, 'never more than the card')
        call assert_true(gpu_plan_bytes(48*GIB, -1_int64, 0_int64, .false.) == 48*GIB, 'a card that does not say: its memory')
        call assert_true(gpu_plan_bytes(48*GIB, 40*GIB, 0_int64, .true.) == 48*GIB, 'memory of the host''s: the headroom counts it')
        call b%new(48*GIB, -1_int64, 4, .false., share_bytes=8*GIB)
        call assert_true(b%share_bytes() == 8*GIB, 'the plan''s share holds, not the card''s even part of 11 GiB')
        call b%hold_resident(5*GIB)
        call assert_true(b%cache_bytes() == 2*GIB, 'the cache beside the tile')
        call assert_true(b%cache_beside(2*GIB, 4*GIB) == GIB, 'the cache beside a larger step')
        call assert_true(b%cache_beside(4*GIB, 4*GIB) == 0_int64, 'none where the step takes the rest')
        call assert_true(b%cache_beside(GIB, GIB/2) == GIB/2, 'never above what the step can use')
        call b%new(48*GIB, -1_int64, 4, .false., share_bytes=0_int64)
        call assert_true(b%share_bytes() == 11*GIB, 'without a plan''s share the even part')
        call b%kill
    end subroutine test_shared_card

    ! calls, bytes by kind, start-up, wait and copy seconds add up per object; the look's calls are counted beside the
    ! device's; of the memory figures a device notes the largest peak and the last active one are kept; a new object
    ! starts at zero with no copy or memory noted, and a record without calls is one line
    subroutine test_counters()
        type(gpu_traffic)  :: a, b
        integer            :: funit, ios, nlines
        character(len=256) :: line, last
        write(*,'(A)') 'test_counters'
        call a%new
        call b%new
        call a%called(3)
        call b%called(2)
        call a%called(1)
        call assert_true(a%calls() == 4_int64 .and. b%calls() == 2_int64, 'each object counts its own calls')
        call a%called_by_look(1)
        call assert_true(a%calls() == 4_int64 .and. a%all_calls() == 5_int64 .and. b%all_calls() == 2_int64, 'the look''s calls are counted beside the device''s')
        call a%add_sent(GPU_SENT_REFS, 1000_int64)
        call a%add_sent(GPU_SENT_REFS, 24_int64)
        call a%add_sent(GPU_SENT_PTCLS, 7_int64)
        call a%add_fetched(GPU_FETCHED_DENSE, 12_int64)
        call a%add_startup(GPU_START_REFS, 0.25_real64)
        call a%add_startup(GPU_START_REFS, 0.5_real64)
        call assert_true(a%bytes_sent(GPU_SENT_REFS) == 1024_int64 .and. a%bytes_sent(GPU_SENT_PTCLS) == 7_int64, 'bytes sent add up by kind')
        call assert_true(a%bytes_fetched(GPU_FETCHED_DENSE) == 12_int64, 'bytes fetched add up by kind')
        call assert_true(abs(a%startup_seconds(GPU_START_REFS) - 0.75_real64) < 1.e-12_real64, 'start-up seconds add up by step')
        call assert_true(a%wait_seconds() == 0._real64, 'no wait before a device records one')
        call a%add_wait(0.5_real64)
        call a%add_wait(1.0_real64)
        call a%add_wait(-3.0_real64)
        call assert_true(abs(a%wait_seconds() - 1.5_real64) < 1.e-12_real64, 'waits add up and a negative one adds nothing')
        call assert_true(abs(a%busy_fraction(6.0_real64) - 0.25_real64) < 1.e-12_real64, 'the busy fraction is the wait over the wall')
        call assert_true(a%busy_fraction(0._real64) < 0._real64, 'and is not given without a wall')
        call assert_true(b%wait_seconds() == 0._real64, 'another object''s wait is untouched')
        call assert_true(a%copy_seconds() < 0._real64, 'no copy seconds before a device times a copy')
        call a%add_copies(0._real64)
        call assert_true(a%copy_seconds() == 0._real64, 'a timed copy of no seconds is a measurement')
        call a%add_copies(0.25_real64)
        call a%add_copies(-1._real64)
        call assert_true(abs(a%copy_seconds() - 0.25_real64) < 1.e-12_real64, 'copies add up and a negative one adds nothing')
        call assert_true(b%copy_seconds() < 0._real64, 'another object''s copies are untouched')
        call assert_true(b%bytes_sent(GPU_SENT_REFS) == 0_int64, 'another object is untouched')
        call assert_true(a%peak_bytes() == -1_int64 .and. a%active_bytes() == -1_int64, 'no memory figure before a device notes one')
        call a%note_memory(-1_int64, 100_int64)
        call assert_true(a%peak_bytes() == -1_int64 .and. a%active_bytes() == 100_int64, 'a figure that was not read changes nothing')
        call a%note_memory(700_int64, 300_int64)
        call a%note_memory(500_int64, 200_int64)
        call assert_true(a%peak_bytes() == 700_int64, 'the largest peak noted is kept')
        call assert_true(a%active_bytes() == 200_int64, 'the active figure is the last one noted')
        call a%note_memory(900_int64, -1_int64)
        call assert_true(a%peak_bytes() == 900_int64 .and. a%active_bytes() == 200_int64, 'a peak alone leaves the active figure')
        call assert_true(b%peak_bytes() == -1_int64, 'another object''s memory figures are untouched')
        call assert_true(a%cache_bytes() == -1_int64, 'no cache size before a device notes one')
        call a%note_memory(-1_int64, -1_int64, cache=400_int64)
        call a%note_memory(-1_int64, -1_int64, cache=250_int64)
        call a%note_memory(-1_int64, -1_int64, cache=-1_int64)
        call assert_true(a%cache_bytes() == 400_int64, 'the largest cache size noted is kept')
        call assert_true(a%peak_bytes() == 900_int64 .and. a%active_bytes() == 200_int64, 'a cache size alone leaves the other figures')
        ! a pass with calls writes its wait, and its busy fraction when given the wall
        call assert_int(1, count_lines(a, 'GPU device wait (s)', .false.), 'a pass with calls writes its wait')
        call assert_int(0, count_lines(a, 'GPU device busy fraction', .false.), 'and no busy fraction without a wall')
        call assert_int(1, count_lines(a, 'GPU device busy fraction', .true.), 'and one with it')
        call assert_int(1, count_lines(a, 'GPU host-device copies (s)', .false.), 'and its copies')
        call assert_int(1, count_lines(a, 'GPU bytes fetched, volumes', .false.), 'and the volumes it fetched')
        call assert_int(1, count_lines(a, 'GPU bytes fetched, solve line sums', .false.), 'and the solve''s line sums')
        call a%new
        call assert_true(a%calls() == 0_int64 .and. a%bytes_sent(GPU_SENT_REFS) == 0_int64, 'a new object starts at zero')
        call assert_true(a%wait_seconds() == 0._real64 .and. a%copy_seconds() < 0._real64, 'and with no wait or copy')
        call assert_true(a%peak_bytes() == -1_int64 .and. a%active_bytes() == -1_int64 .and. a%cache_bytes() == -1_int64, &
            &'and with no memory figure noted')
        ! a pass that made no call writes its count alone
        open(newunit=funit, status='scratch', action='readwrite')
        call a%write_bench(funit, 'test')
        rewind(funit)
        nlines = 0
        do
            read(funit,'(A)',iostat=ios) line
            if( ios /= 0 ) exit
            nlines = nlines + 1
            last   = line
        end do
        close(funit)
        call assert_int(1, nlines, 'a pass without calls writes one line')
        if( nlines == 1 ) call assert_true(index(last, 'GPU library calls (look and pass)') > 0, 'which is its calls with its look''s')
        call a%kill
        call b%kill
    end subroutine test_counters

    ! the lines of t's bench record that hold what, written with a wall of 6 s (l_wall) or without one
    integer function count_lines( t, what, l_wall ) result( n )
        type(gpu_traffic), intent(in) :: t
        character(len=*),  intent(in) :: what
        logical,           intent(in) :: l_wall
        character(len=256) :: line
        integer            :: funit, ios
        open(newunit=funit, status='scratch', action='readwrite')
        if( l_wall )then
            call t%write_bench(funit, 'test', wall=6.0_real64)
        else
            call t%write_bench(funit, 'test')
        endif
        rewind(funit)
        n = 0
        do
            read(funit,'(A)',iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line, what) > 0 ) n = n + 1
        end do
        close(funit)
    end function count_lines

end module simple_gpu_traffic_tester
