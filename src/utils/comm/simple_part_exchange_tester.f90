!@descr: tests of the parts' exchange in one process: layouts, both carriers, ordered reductions and planted faults
! The shared carrier runs on a backing made here, a writer mapping it a second time through a socket pair as a lane
! does; the file carrier in a directory whose path holds a blank, and by threads at once. Every planted fault must
! be refused or detected.
module simple_part_exchange_tester
use, intrinsic :: iso_fortran_env, only: int8, int32, int64, real32, real64
use simple_string,                 only: string
use simple_string_utils,           only: int2str
use simple_shared_memory,          only: shared_memory
use simple_part_layout,            only: part_layout, px_sum, px_product, px_align, PX_I4, PX_I8, PX_R4, PX_R8, PX_C4,&
    &PX_CH, PX_ALIGNMENT
use simple_part_exchange,          only: part_exchange, part_slot, exchange_bytes
use simple_test_utils,             only: assert_true, assert_false, assert_int, enter_fixture, leave_fixture, tests_failed
implicit none

public :: run_all_part_exchange_tests
private

integer, parameter :: FAMILY = 7
integer, parameter :: F_LENS   = 1, F_B = 2, F_D = 3, F_MASS = 4, F_PROV = 5, F_IDS = 6 ! the fields of the test slot
integer, parameter :: NITEMS   = 2
integer, parameter :: NELEM    = 1000 ! capacity of the variable fields
integer, parameter :: MAXPARTS = 5

! a part's B field as the master reads it
type :: cbuf
    complex(real32), pointer :: p(:) => null()
end type cbuf

contains

    subroutine run_all_part_exchange_tests()
        write(*,'(A)') '**** running all part exchange tests ****'
        call test_layout()
        call test_round_trips()
        call test_readers_at_once()
        call test_planted_faults_files()
        call test_planted_faults_shared()
        call test_two_masters_one_backing()
        call test_shared_resident()
        call test_descriptor_timeout()
    end subroutine run_all_part_exchange_tests

    ! what a process holds of a backing: the pages it touches count from then on (Linux's count runs up to 64 pages
    ! behind a thread), none before and none of a private mapping
    subroutine test_shared_resident()
        integer(int64), parameter :: NBYTES = 16777216_int64, NCOUNTED = NBYTES / 8_int64 * 7_int64
        type(shared_memory) :: mem
        integer(int8), pointer :: b(:)
        logical :: l_ok
        write(*,'(A)') 'test_shared_resident'
        call mem%new(NBYTES, l_ok)
        call assert_true(l_ok, 'a shared object to touch')
        call assert_true(mem%resident_bytes() <= NBYTES - NCOUNTED, 'an untouched object holds no memory')
        b => mem%view(0_int64, NBYTES)
        b = 1_int8
        call assert_true(mem%resident_bytes() >= NCOUNTED, 'the touched pages of a shared object count')
        call assert_true(mem%resident_bytes() <= NBYTES, 'and at most the object')
        call mem%kill()
        call assert_true(mem%resident_bytes() == 0_int64, 'none once it is gone')
        call mem%new_private(NBYTES, l_ok)
        b => mem%view(0_int64, NBYTES)
        b = 1_int8
        call assert_true(mem%resident_bytes() == 0_int64, 'a private mapping has no shared pages')
        call mem%kill()
    end subroutine test_shared_resident

    ! offsets aligned, sizes exact, identity by the whole table, and every overflow refused
    subroutine test_layout()
        type(part_layout) :: a, b, bad, layouts(2,1)
        integer(int64)    :: cap, off
        integer           :: id, kind
        write(*,'(A)') 'test_layout'
        a = test_layout_of(NELEM)
        call a%field(2, id, kind, cap, off)
        call assert_true(id == F_B .and. kind == PX_C4 .and. cap == int(NELEM, int64), 'the second field as added')
        call assert_true(modulo(off, int(PX_ALIGNMENT, int64)) == 0_int64 .and. off > 0_int64, 'at an aligned offset')
        call assert_true(modulo(a%slot_bytes(), int(PX_ALIGNMENT, int64)) == 0_int64, 'a slot is a multiple of the alignment')
        call assert_true(a%slot_bytes() >= a%table_bytes() + int(NELEM, int64) * (4 + 8 + 4) + 8 + 64 + 8 * NELEM,&
            &'and holds every field')
        b = test_layout_of(NELEM)
        call assert_true(a%same(b), 'two layouts of the same fields are the same')
        b = test_layout_of(NELEM + 1)
        call assert_false(a%same(b), 'another capacity is another layout')
        call bad%new(FAMILY)
        call bad%add(1, PX_I4, 4_int64)
        call bad%add(1, PX_R4, 4_int64)
        call assert_true(bad%slot_bytes() == -1_int64, 'a field added twice invalidates the layout')
        call bad%new(FAMILY)
        call bad%add(1, 99, 4_int64)
        call assert_true(bad%slot_bytes() == -1_int64, 'and so does an unknown kind')
        call bad%new(FAMILY)
        call bad%add(1, PX_C4, -1_int64)
        call assert_true(bad%slot_bytes() == -1_int64, 'and a negative capacity')
        call bad%new(FAMILY)
        call bad%add(1, PX_C4, 2_int64**61)
        call assert_true(bad%slot_bytes() == -1_int64, 'and a capacity whose bytes overflow')
        call assert_true(px_sum(huge(1_int64), 1_int64) == -1_int64 .and. px_product(huge(1_int64), 2_int64) == -1_int64,&
            &'a sum and a product that overflow are refused')
        call assert_true(px_align(huge(1_int64) - 3_int64) == -1_int64 .and. px_align(65_int64) == 128_int64,&
            &'alignment, and its overflow')
        ! Keep the allocatable field tables in named owners across the call.
        layouts(1,1) = a
        layouts(2,1) = bad
        call assert_true(exchange_bytes(layouts) == -1_int64, 'an exchange of an invalid layout has no size')
        call a%kill()
        call b%kill()
        call bad%kill()
    end subroutine test_layout

    ! 1 to 5 parts on both carriers, the writers finishing in reverse part order, part 2 publishing an empty
    ! contribution and every part short lengths: the master's ordered sums are byte for byte the same on both
    ! carriers and at 1, 2 and 4 threads, and equal the sums of the contributions made directly
    subroutine test_round_trips()
        type(string) :: cwd_saved, root
        real(real32) :: sum_files(NELEM, NITEMS), sum_shared(NELEM, NITEMS), sum_ref(NELEM, NITEMS), sum_t(NELEM, NITEMS)
        real(real64) :: mass_files, mass_shared
        integer      :: nfail0, nparts, nthr
        logical      :: l_same, l_threads
        write(*,'(A)') 'test_round_trips'
        nfail0 = tests_failed
        call enter_fixture('part exchange', cwd_saved, root)
        l_same    = .true.
        l_threads = .true.
        do nparts = 1, MAXPARTS
            call reference_sums(nparts, sum_ref)
            call run_pass(nparts, .false., 1, sum_files, mass_files)
            call run_pass(nparts, .true., 1, sum_shared, mass_shared)
            l_same = l_same .and. all(transfer(sum_files, 1_int8, size(sum_files) * 4) == &
                &transfer(sum_shared, 1_int8, size(sum_shared) * 4)) .and. mass_files == mass_shared
            l_same = l_same .and. all(transfer(sum_files, 1_int8, size(sum_files) * 4) == &
                &transfer(sum_ref, 1_int8, size(sum_ref) * 4))
            do nthr = 2, 4, 2
                call run_pass(nparts, .true., nthr, sum_t, mass_shared)
                l_threads = l_threads .and. all(transfer(sum_t, 1_int8, size(sum_t) * 4) == &
                    &transfer(sum_ref, 1_int8, size(sum_ref) * 4))
                call run_pass(nparts, .false., nthr, sum_t, mass_files)
                l_threads = l_threads .and. all(transfer(sum_t, 1_int8, size(sum_t) * 4) == &
                    &transfer(sum_ref, 1_int8, size(sum_ref) * 4))
            enddo
        enddo
        call assert_true(l_same, 'files and shared memory give the direct sums byte for byte, 1 to 5 parts')
        call assert_true(l_threads, 'at 2 and 4 threads as well')
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_round_trips

    ! one pass of nparts on a carrier, the master's sums of the B field (real parts) and the masses with nthr threads
    subroutine run_pass( nparts, l_shared, nthr, sums, mass )
        integer,      intent(in)  :: nparts, nthr
        logical,      intent(in)  :: l_shared
        real(real32), intent(out) :: sums(NELEM, NITEMS)
        real(real64), intent(out) :: mass
        type(part_exchange) :: master, worker
        type(shared_memory), target      :: backing, mapped
        type(shared_memory), pointer     :: pb, pw
        type(part_layout),   allocatable :: lay(:,:)
        type(string),        allocatable :: fnames(:,:)
        type(part_slot) :: slots(MAXPARTS)
        real(real64), pointer :: m(:)
        integer :: ip, it
        logical :: ok
        call new_set(nparts, lay, fnames)
        pb => null()
        if( l_shared )then
            call backing%new(exchange_bytes(lay), ok)
            call assert_true(ok, 'a shared backing is made')
            pb => backing
        endif
        call master%begin_pass(lay, fnames, pb)
        pw => null()
        if( l_shared )then
            call map_again(backing, mapped)
            pw => mapped
        endif
        call worker%adopt(master%job_text(), pw)
        call assert_true(worker%is_shared() .eqv. l_shared, 'the worker takes the carrier of its JOB')
        do ip = nparts, 1, -1
            call write_part(worker, ip, lay(1,ip), fnames(:,ip))
        enddo
        call master%seal()
        sums = 0.
        mass = 0._real64
        do it = 1, NITEMS
            do ip = 1, nparts
                call master%open_slot(ip, it, lay(it,ip), fnames(it,ip), slots(ip))
            enddo
            call ordered_sum(slots(1:nparts), nthr, sums(:,it))
            do ip = 1, nparts
                m => slots(ip)%r8(F_MASS)
                mass = mass + m(1)
                call slots(ip)%kill()
            enddo
        enddo
        call master%finish_pass()
        call worker%kill()
        call mapped%kill()
        call backing%kill()
        if( .not. l_shared )then
            do ip = 1, nparts
                call assert_false(file_there(fnames(1,ip)), 'the master deletes the files of a finished pass')
            enddo
        endif
    end subroutine run_pass

    ! adds the B fields' real parts of slots in part order; each thread owns a range of elements
    subroutine ordered_sum( slots, nthr, sums )
        type(part_slot), intent(in)    :: slots(:)
        integer,         intent(in)    :: nthr
        real(real32),    intent(inout) :: sums(:)
        type(cbuf), allocatable :: views(:)
        integer :: ip, i
        allocate(views(size(slots)))
        do ip = 1, size(slots)
            views(ip)%p => slots(ip)%c4(F_B)
        enddo
        !$omp parallel do num_threads(nthr) default(shared) private(i,ip) schedule(static) proc_bind(close)
        do i = 1, size(sums)
            do ip = 1, size(views)
                if( i <= size(views(ip)%p) ) sums(i) = sums(i) + real(views(ip)%p(i))
            enddo
        enddo
        !$omp end parallel do
    end subroutine ordered_sum

    ! the same sums from the contributions themselves
    subroutine reference_sums( nparts, sums )
        integer,      intent(in)  :: nparts
        real(real32), intent(out) :: sums(NELEM, NITEMS)
        integer :: ip, it, i, n
        sums = 0.
        do it = 1, NITEMS
            do ip = 1, nparts
                n = part_len(ip, it)
                do i = 1, n
                    sums(i,it) = sums(i,it) + real(value_of(ip, it, i))
                enddo
            enddo
        enddo
    end subroutine reference_sums

    ! part ip's contributions: each item's B and D at its short length, the lengths, a mass, a provenance, ids
    subroutine write_part( exch, ip, lay, fnames )
        type(part_exchange), intent(inout) :: exch
        integer,             intent(in)    :: ip
        type(part_layout),   intent(in)    :: lay
        type(string),        intent(in)    :: fnames(:)
        type(part_slot) :: slot
        complex(real32),  pointer :: b(:)
        real(real32),     pointer :: d(:)
        integer(int32),   pointer :: lens(:)
        real(real64),     pointer :: m(:)
        integer(int64),   pointer :: ids(:)
        character(len=1), pointer :: prov(:)
        integer :: it, i, n
        do it = 1, NITEMS
            call exch%create_slot(ip, it, lay, fnames(it), slot)
            n = part_len(ip, it)
            b    => slot%c4(F_B)
            d    => slot%r4(F_D)
            lens => slot%i4(F_LENS)
            m    => slot%r8(F_MASS)
            ids  => slot%i8(F_IDS)
            prov => slot%ch(F_PROV)
            do i = 1, n
                b(i) = value_of(ip, it, i)
                d(i) = real(i + ip)
            enddo
            lens    = n
            m(1)    = real(ip, real64) * 0.5_real64
            ids(1)  = int(ip, int64) * 1000000000000_int64
            prov(1) = achar(64 + ip)
            call slot%set_len(F_B, int(n, int64))
            call slot%set_len(F_D, int(n, int64))
            call slot%publish()
            call slot%kill()
        enddo
    end subroutine write_part

    ! the elements a part publishes: part 2 none (an empty contribution), the others fewer than the capacity
    integer function part_len( ip, it )
        integer, intent(in) :: ip, it
        part_len = 0
        if( ip /= 2 ) part_len = NELEM - 37 * ip - 11 * it
    end function part_len

    complex(real32) function value_of( ip, it, i )
        integer, intent(in) :: ip, it, i
        value_of = cmplx(real(modulo(i * 7919 + ip * 104729 + it * 31, 1009)) * 0.001 + 0.1 * real(ip), real(-i), real32)
    end function value_of

    ! threads open the items of one pass on files at once, as a map's two halves are read: names of unlike length, and
    ! every open must find its own file, whole. A clash is rare, so the readers are more than two and the slots small
    subroutine test_readers_at_once()
        integer, parameter :: NREADERS = 8, NROUNDS = 3000
        type(string)        :: cwd_saved, root
        type(part_exchange) :: master, worker
        type(shared_memory), pointer :: none
        type(part_slot)   :: slot
        type(part_layout) :: lay(NREADERS,1)
        type(string)      :: fnames(NREADERS,1)
        integer(int32), pointer :: ids(:)
        integer :: nfailed(NREADERS), nwrong(NREADERS), nfail0, it
        write(*,'(A)') 'test_readers_at_once'
        none => null()
        nfail0 = tests_failed
        call enter_fixture('part exchange readers', cwd_saved, root)
        do it = 1, NREADERS
            fnames(it,1) = 'contribution_'//repeat('of_the_other_half_', it)//'part1.bin'
            call lay(it,1)%new(FAMILY)
            call lay(it,1)%add(F_LENS, PX_I4, 1_int64)
        enddo
        call master%begin_pass(lay, fnames, none)
        do it = 1, NREADERS
            call worker%create_slot(1, it, lay(it,1), fnames(it,1), slot)
            ids => slot%i4(F_LENS)
            ids =  it
            call slot%publish()
            call slot%kill()
        enddo
        call master%seal()
        nfailed = 0
        nwrong  = 0
        !$omp parallel do num_threads(NREADERS) default(shared) private(it) schedule(static,1) proc_bind(close)
        do it = 1, NREADERS
            call read_often(master, it, NROUNDS, lay(it,1), fnames(it,1), nfailed(it), nwrong(it))
        enddo
        !$omp end parallel do
        call assert_int(0, sum(nfailed), 'threads open their files at once: none fails')
        call assert_int(0, sum(nwrong), 'and each reads its own contribution')
        if( sum(nfailed) > 0 ) write(*,'(A)') 'the last failure: '//master%why()
        call master%finish_pass()
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_readers_at_once

    ! opens item it of part 1 nrounds times: the opens that failed, and those whose contribution is not the item's
    subroutine read_often( exch, it, nrounds, lay, fname, nfailed, nwrong )
        type(part_exchange), intent(inout) :: exch
        integer,             intent(in)    :: it, nrounds
        type(part_layout),   intent(in)    :: lay
        type(string),        intent(in)    :: fname
        integer,             intent(out)   :: nfailed, nwrong
        type(part_slot) :: slot
        integer(int32), pointer :: ids(:)
        integer :: i
        logical :: ok
        nfailed = 0
        nwrong  = 0
        do i = 1, nrounds
            call exch%open_slot(1, it, lay, fname, slot, ok)
            if( .not. ok )then
                nfailed = nfailed + 1
                cycle
            endif
            ids => slot%i4(F_LENS)
            if( any(ids /= it) ) nwrong = nwrong + 1
            call slot%kill()
        enddo
    end subroutine read_often

    ! ---- planted faults ----

    ! on files: a missing, short, wrong-version, wrong-item or wrong-field contribution, a duplicate, an overflow
    ! and a stale temporary are refused or detected
    subroutine test_planted_faults_files()
        type(string)        :: cwd_saved, root
        type(part_exchange) :: master, worker
        type(shared_memory), pointer     :: none
        type(part_layout),   allocatable :: lay(:,:)
        type(string),        allocatable :: fnames(:,:)
        type(part_layout) :: other
        type(part_slot)   :: slot
        integer           :: nfail0, funit
        logical           :: ok
        write(*,'(A)') 'test_planted_faults_files'
        nfail0 = tests_failed
        call enter_fixture('part exchange faults', cwd_saved, root)
        none => null()
        call new_set(2, lay, fnames)
        ! a stale temporary of a crashed writer does not survive the start of a pass, nor make a slot published
        open(newunit=funit, file=fnames(1,1)%to_char()//'.tmp', status='replace', action='write')
        write(funit,'(a)') 'stale'
        close(funit)
        call master%begin_pass(lay, fnames, none)
        call assert_false(file_there(fnames(1,1)//'.tmp'), 'a stale temporary is deleted at the start of a pass')
        call worker%adopt('', none)
        call write_part(worker, 1, lay(1,1), fnames(:,1))
        call master%seal(ok)
        call assert_false(ok, 'a missing contribution fails the seal')
        call assert_true(index(master%why(), 'missing') > 0, 'and names it')
        call write_part(worker, 2, lay(1,2), fnames(:,2))
        call master%seal(ok)
        call assert_true(ok, 'the complete set seals')
        ! a requeued part finds what its stopped attempt left: the item it finished and the temporary it did not
        open(newunit=funit, file=fnames(1,1)%to_char()//'.tmp', status='replace', action='write')
        write(funit,'(a)') 'stale'
        close(funit)
        call poke_i4(fnames(1,1), 8_int64, 2)
        call write_part(worker, 1, lay(1,1), fnames(:,1))
        call assert_false(file_there(fnames(1,1)//'.tmp'), 'a requeued part leaves no temporary')
        call master%seal(ok)
        call assert_true(ok, 'a requeued part replaces the files of its stopped attempt')
        ! one slot is published once
        call worker%create_slot(1, 1, lay(1,1), fnames(1,1), slot)
        call slot%publish(ok)
        call slot%publish(ok)
        call assert_false(ok, 'a second publication of one slot is refused')
        call slot%kill()
        call write_part(worker, 1, lay(1,1), fnames(:,1))
        ! a name whose directory does not exist: refused, no temporary left
        call worker%create_slot(1, 1, lay(1,1), string('no_such_directory/contribution.bin'), slot)
        call slot%publish(ok)
        call assert_false(ok, 'a publication to a directory that does not exist is refused')
        call assert_false(file_there(string('no_such_directory/contribution.bin.tmp')), 'and leaves no temporary')
        call slot%kill()
        ! an overflow of a field is refused
        call worker%create_slot(1, 1, lay(1,1), string('overflow.bin'), slot)
        call slot%set_len(F_B, int(NELEM + 1, int64), ok)
        call assert_false(ok, 'a length beyond the capacity is refused')
        call slot%kill()
        ! another field table, another item, a short file and another version are detected
        other = test_layout_of(NELEM + 1)
        call master%open_slot(1, 1, other, fnames(1,1), slot, ok)
        call assert_false(ok, 'a reader of another layout refuses the slot')
        call master%open_slot(1, 2, lay(2,1), fnames(1,1), slot, ok)
        call assert_false(ok, 'a file of another item is refused')
        call truncate_by_one(fnames(2,1))
        call master%open_slot(1, 2, lay(2,1), fnames(2,1), slot, ok)
        call assert_false(ok, 'a truncated file is refused')
        call assert_true(index(master%why(), 'bytes') > 0, 'by its size')
        call poke_i4(fnames(1,2), 8_int64, 2)
        call master%open_slot(2, 1, lay(1,2), fnames(1,2), slot, ok)
        call assert_false(ok, 'another format version is refused')
        ! the offset of the second field: header, one table row, then the row's offset entry
        call poke_i4(fnames(2,2), 64_int64 + 32_int64 + 24_int64, 3)
        call master%open_slot(2, 2, lay(2,2), fnames(2,2), slot, ok)
        call assert_false(ok, 'a field at another offset is refused')
        call master%seal(ok)
        call assert_false(ok, 'and the seal fails on the first')
        call master%finish_pass()
        call assert_false(file_there(fnames(1,1)) .or. file_there(fnames(2,2)), 'the pass''s files are deleted at its end')
        call master%kill()
        call worker%kill()
        call other%kill()
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_planted_faults_files

    ! on shared memory: a missing or duplicate publication, a late writer of a previous generation, a writer of a
    ! retired generation, an overlapping directory row, a JOB's identity of another run and another layout
    subroutine test_planted_faults_shared()
        type(part_exchange) :: master, worker, stale
        type(shared_memory), target      :: backing, mapped, mapped2
        type(shared_memory), pointer     :: pb, pw, ps
        type(part_layout),   allocatable :: lay(:,:)
        type(string),        allocatable :: fnames(:,:)
        type(part_layout) :: other
        type(part_slot)   :: slot, late
        integer(int8), pointer :: d(:)
        integer(int64) :: off2
        logical        :: ok
        write(*,'(A)') 'test_planted_faults_shared'
        call new_set(2, lay, fnames)
        call backing%new(exchange_bytes(lay), ok)
        pb => backing
        call master%begin_pass(lay, fnames, pb)
        call map_again(backing, mapped)
        pw => mapped
        call worker%adopt(master%job_text(), pw, ok)
        call assert_true(ok, 'a worker adopts the JOB''s backing')
        call worker%adopt('px 1 1 '//int2str(int(backing%bytes())), pw, ok)
        call assert_false(ok, 'the identity of another run is refused')
        call worker%adopt(master%job_text(), pw)
        call write_part(worker, 1, lay(1,1), fnames(:,1))
        call master%seal(ok)
        call assert_false(ok, 'an unpublished slot fails the seal')
        call assert_true(index(master%why(), 'not published') > 0, 'and is named')
        call worker%create_slot(1, 1, lay(1,1), fnames(1,1), slot, ok)
        call assert_false(ok, 'a published slot is not opened for writing again')
        other = test_layout_of(NELEM + 1)
        call worker%create_slot(2, 1, other, fnames(1,2), slot, ok)
        call assert_false(ok, 'nor a slot of another layout')
        ! a writer of this generation is still open when the master starts the next pass
        call map_again(backing, mapped2)
        ps => mapped2
        call stale%adopt(master%job_text(), ps)
        call stale%create_slot(2, 1, lay(1,2), fnames(1,2), late)
        call master%begin_pass(lay, fnames, pb)
        call late%publish(ok)
        call assert_false(ok, 'a late writer of the previous generation publishes nothing')
        call late%kill()
        call stale%kill()
        call mapped2%kill()
        call stale%adopt(master%job_text(), ps, ok)
        call assert_false(ok, 'a JOB''s identity on an unmapped backing is refused')
        call worker%adopt(master%job_text(), pw)
        call write_part(worker, 1, lay(1,1), fnames(:,1))
        call write_part(worker, 2, lay(1,2), fnames(:,2))
        call master%seal(ok)
        call assert_true(ok, 'the next generation seals once complete')
        ! a directory row moved onto another slot is detected by the slot's own header
        d => backing%view(64_int64 + 16_int64 * 1_int64, 8_int64)
        off2 = transfer(d, 0_int64)
        d    = transfer(transfer(backing%view(64_int64, 8_int64), 0_int64), d)
        call master%open_slot(1, 2, lay(2,1), fnames(2,1), slot, ok)
        call assert_false(ok, 'a slot whose row points at another slot is refused')
        call assert_true(index(master%why(), 'it holds part') > 0, 'by the header it finds there')
        d = transfer(off2, d)
        call master%open_slot(1, 2, lay(2,1), fnames(2,1), slot, ok)
        call assert_true(ok, 'and read once the row is restored')
        call slot%kill()
        ! a writer whose generation is retired before it publishes
        call master%begin_pass(lay, fnames, pb)
        call worker%adopt(master%job_text(), pw)
        call worker%create_slot(1, 1, lay(1,1), fnames(1,1), late, ok)
        call assert_true(ok, 'a writer opens an empty slot of the live generation')
        call master%finish_pass()
        call late%publish(ok)
        call assert_false(ok, 'a writer of a retired generation publishes nothing')
        call late%kill()
        call master%kill()
        call worker%kill()
        call mapped%kill()
        call backing%kill()
        call other%kill()
    end subroutine test_planted_faults_shared

    ! two masters on one backing in turn: the first's late finish_pass leaves the second's generation live
    subroutine test_two_masters_one_backing()
        type(part_exchange) :: first, second, worker
        type(shared_memory), target      :: backing, mapped
        type(shared_memory), pointer     :: pb, pw
        type(part_layout),   allocatable :: lay(:,:)
        type(string),        allocatable :: fnames(:,:)
        type(part_slot) :: slot
        integer         :: ip, it
        logical         :: ok, l_all
        write(*,'(A)') 'test_two_masters_one_backing'
        call new_set(2, lay, fnames)
        call backing%new(exchange_bytes(lay), ok)
        pb => backing
        call first%begin_pass(lay, fnames, pb)
        call first%create_slot(1, 1, lay(1,1), fnames(1,1), slot)
        call second%begin_pass(lay, fnames, pb)
        call slot%publish(ok)
        call assert_false(ok, 'a writer from the previous run cannot publish into the same generation of a new run')
        call slot%kill()
        call map_again(backing, mapped)
        pw => mapped
        call worker%adopt(second%job_text(), pw)
        call first%finish_pass()
        l_all = .true.
        do ip = 1, 2
            do it = 1, NITEMS
                call worker%create_slot(ip, it, lay(it,ip), fnames(it,ip), slot, ok)
                if( ok ) call slot%publish(ok)
                l_all = l_all .and. ok
                call slot%kill()
            enddo
        enddo
        call assert_true(l_all, 'the second master''s writers publish after the first master''s finish')
        call second%seal(ok)
        call assert_true(ok, 'and its set seals')
        call second%kill()
        call first%kill()
        call worker%kill()
        call mapped%kill()
        call backing%kill()
    end subroutine test_two_masters_one_backing

    ! ---- helpers ----

    type(part_layout) function test_layout_of( nelem ) result( lay )
        integer, intent(in) :: nelem
        call lay%new(FAMILY)
        call lay%add(F_LENS, PX_I4, int(nelem, int64))
        call lay%add(F_B,    PX_C4, int(nelem, int64))
        call lay%add(F_D,    PX_R4, int(nelem, int64))
        call lay%add(F_MASS, PX_R8, 1_int64)
        call lay%add(F_PROV, PX_CH, 64_int64)
        call lay%add(F_IDS,  PX_I8, int(nelem, int64))
    end function test_layout_of

    subroutine new_set( nparts, lay, fnames )
        integer,                        intent(in)  :: nparts
        type(part_layout), allocatable, intent(out) :: lay(:,:)
        type(string),      allocatable, intent(out) :: fnames(:,:)
        integer :: ip, it
        allocate(lay(NITEMS, nparts), fnames(NITEMS, nparts))
        do ip = 1, nparts
            do it = 1, NITEMS
                lay(it,ip)    = test_layout_of(NELEM)
                fnames(it,ip) = 'contribution_item'//int2str(it)//'_part'//int2str(ip)//'.bin'
            enddo
        enddo
    end subroutine new_set

    ! a second mapping of backing's object, as a lane receives it: through a socket pair
    subroutine map_again( backing, mapped )
        use simple_syslib,               only: socketpair_cloexec
        use simple_posix,                only: c_close
        use, intrinsic :: iso_c_binding, only: c_int
        type(shared_memory), intent(inout) :: backing, mapped
        integer(c_int) :: socks(2), rc
        logical        :: ok
        rc = socketpair_cloexec(socks)
        call assert_int(0, int(rc), 'a socket pair')
        ok = backing%send(int(socks(1)), 11_int64, 22_int64)
        call assert_true(ok, 'the backing''s descriptor is sent')
        call mapped%receive(int(socks(2)), 11_int64, 22_int64, 1000, ok)
        call assert_true(ok .and. mapped%bytes() == backing%bytes(), 'and received and mapped')
        rc = c_close(socks(1))
        rc = c_close(socks(2))
    end subroutine map_again

    logical function file_there( fname )
        class(string), intent(in) :: fname
        inquire(file=fname%to_char(), exist=file_there)
    end function file_there

    ! the file one byte shorter
    subroutine truncate_by_one( fname )
        type(string), intent(in) :: fname
        integer(int8), allocatable :: bytes(:)
        integer(int64) :: n
        integer        :: funit
        inquire(file=fname%to_char(), size=n)
        allocate(bytes(n))
        open(newunit=funit, file=fname%to_char(), access='stream', action='read', status='old')
        read(funit) bytes
        close(funit, status='delete')
        open(newunit=funit, file=fname%to_char(), access='stream', action='write', status='new')
        write(funit) bytes(1:n-1)
        close(funit)
    end subroutine truncate_by_one

    ! a 32-bit value v written at byte offset off (0-based) of the file
    subroutine poke_i4( fname, off, v )
        type(string),   intent(in) :: fname
        integer(int64), intent(in) :: off
        integer,        intent(in) :: v
        integer :: funit
        open(newunit=funit, file=fname%to_char(), access='stream', action='readwrite', status='old')
        write(funit, pos=off + 1_int64) int(v, int32)
        close(funit)
    end subroutine poke_i4

    subroutine test_descriptor_timeout()
        use simple_posix, only: c_poll_remaining_ms
        integer(int64), parameter :: START_NS = 900000000_int64
        integer,        parameter :: WAIT_MS  = 10000
        write(*,'(A)') 'test_descriptor_timeout'
        ! A retry across a second boundary can have a smaller nanosecond field than the start.
        call assert_int(850, c_poll_remaining_ms(START_NS, 10050200000_int64, WAIT_MS), '849.8 ms left needs an 850 ms poll')
        call assert_int(1, c_poll_remaining_ms(START_NS, 10899000000_int64, WAIT_MS), 'one whole millisecond stays one')
        call assert_int(1, c_poll_remaining_ms(START_NS, 10899500000_int64, WAIT_MS), 'the final half millisecond still polls')
        call assert_int(0, c_poll_remaining_ms(START_NS, 10900000000_int64, WAIT_MS), 'no poll at the deadline')
        call assert_int(0, c_poll_remaining_ms(START_NS, 11000000000_int64, WAIT_MS), 'no negative poll after the deadline')
    end subroutine test_descriptor_timeout

end module simple_part_exchange_tester
