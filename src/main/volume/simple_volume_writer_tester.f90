!@descr: unit tests of the writer of volumes beside the caller's work (simple_volume_writer)
! A volume handed to the writer gives the file image%write gives, byte for byte, also when the volume is changed
! before the join; no more than the slots are pending; a file handed over twice holds the second volume; a transfer
! that fails reaches the joiner as its status. Planted: a file compared with another volume's.
submodule (simple_volume_writer) simple_volume_writer_tester
use, intrinsic :: iso_fortran_env, only: int8
use simple_test_utils,             only: assert_true, assert_int
use simple_syslib,                 only: del_file, file_exists
implicit none

integer, parameter :: WBOX  = 24
real,    parameter :: WSMPD = 1.7

contains

    module subroutine run_all_volume_writer_tests()
        write(*,'(A)') '**** running all volume writer tests ****'
        call test_bytes_of_write()
        call test_bound_and_same_name()
        call test_failed_transfer()
    end subroutine run_all_volume_writer_tests

    ! a volume whose voxels depend on its seed
    subroutine make_volume( vol, seed )
        type(image), intent(inout) :: vol
        integer,     intent(in)    :: seed
        real, allocatable :: v(:,:,:)
        integer :: i, j, k
        allocate(v(WBOX,WBOX,WBOX))
        do k = 1, WBOX
            do j = 1, WBOX
                do i = 1, WBOX
                    v(i,j,k) = sin(0.37 * real(i + seed)) * cos(0.23 * real(j)) + 0.01 * real(k * seed)
                end do
            end do
        end do
        call vol%new([WBOX,WBOX,WBOX], WSMPD)
        call vol%set_rmat(v, .false.)
    end subroutine make_volume

    ! whether two files hold the same bytes
    logical function same_bytes( fa, fb )
        type(string), intent(in) :: fa, fb
        integer(int8), allocatable :: a(:), b(:)
        integer :: ua, ub, na, nb
        same_bytes = .false.
        inquire(file=fa%to_char(), size=na)
        inquire(file=fb%to_char(), size=nb)
        if( na /= nb .or. na < 1 ) return
        allocate(a(na), b(nb))
        open(newunit=ua, file=fa%to_char(), access='stream', form='unformatted', status='old', action='read')
        read(ua) a
        close(ua)
        open(newunit=ub, file=fb%to_char(), access='stream', form='unformatted', status='old', action='read')
        read(ub) b
        close(ub)
        same_bytes = all(a == b)
    end function same_bytes

    subroutine test_bytes_of_write()
        class(volume_writer), allocatable :: writer
        type(image)  :: vol, other
        type(string) :: f_ref, f_beside, f_other
        write(*,'(A)') 'test_bytes_of_write'
        f_ref    = 'volume_writer_ref.mrc'
        f_beside = 'volume_writer_beside.mrc'
        f_other  = 'volume_writer_other.mrc'
        allocate(writer)
        call writer%new
        call make_volume(vol, 3)
        call make_volume(other, 4)
        call vol%write(f_ref, del_if_exists=.true.)
        call other%write(f_other, del_if_exists=.true.)
        call writer%write(vol, f_beside)
        call assert_true(writer%npending() == 1, 'a volume handed over is pending')
        ! the volume is the caller's again at once: the file holds what was handed over
        call vol%mul(0.)
        call writer%join
        call assert_int(0, writer%npending(), 'nothing is pending after the join')
        call assert_true(same_bytes(f_ref, f_beside), 'the file written beside is image%write''s byte for byte')
        call assert_true(.not. same_bytes(f_other, f_beside), 'plant: another volume''s file is not')
        call writer%kill
        call writer%kill
        call writer%join
        call vol%kill
        call other%kill
        call del_file(f_ref)
        call del_file(f_beside)
        call del_file(f_other)
    end subroutine test_bytes_of_write

    subroutine test_bound_and_same_name()
        integer,              parameter   :: NVOL = VOLUME_WRITER_SLOTS + 3
        class(volume_writer), allocatable :: writer
        type(image)      :: vol
        type(string)     :: f_ref(NVOL), f_beside(NVOL), f_twice
        character(len=2) :: tag
        integer          :: i, most
        logical          :: same
        write(*,'(A)') 'test_bound_and_same_name'
        allocate(writer)
        call writer%new
        most = 0
        do i = 1, NVOL
            write(tag,'(I2.2)') i
            f_ref(i)    = 'volume_writer_ref'//tag//'.mrc'
            f_beside(i) = 'volume_writer_beside'//tag//'.mrc'
            call make_volume(vol, i)
            call vol%write(f_ref(i), del_if_exists=.true.)
            call writer%write(vol, f_beside(i))
            most = max(most, writer%npending())
        end do
        call assert_true(most <= VOLUME_WRITER_SLOTS, 'no more volumes are pending than the writer has slots')
        ! one name twice without a join between: the second volume is the file's
        f_twice = 'volume_writer_twice.mrc'
        call make_volume(vol, 1)
        call writer%write(vol, f_twice)
        call make_volume(vol, NVOL)
        call writer%write(vol, f_twice)
        call writer%join
        same = .true.
        do i = 1, NVOL
            same = same .and. same_bytes(f_ref(i), f_beside(i))
        end do
        call assert_true(same, 'every volume handed over beyond the slots is written whole')
        call assert_true(same_bytes(f_ref(NVOL), f_twice), 'a file handed over twice holds the second volume')
        call writer%kill
        call vol%kill
        do i = 1, NVOL
            call del_file(f_ref(i))
            call del_file(f_beside(i))
        end do
        call del_file(f_twice)
    end subroutine test_bound_and_same_name

    ! A slot prepared as write prepares it, its unit then replaced by one that is not open for writing: the thread's
    ! transfer fails and the joiner gets its status; a sound slot beside it gives zero
    subroutine test_failed_transfer()
        class(volume_writer), allocatable :: writer
        type(write_slot),     pointer     :: slot
        type(image)  :: vol
        type(string) :: f_bad, f_good, f_ro
        integer      :: io_stat, ro_unit, own_unit
        write(*,'(A)') 'test_failed_transfer'
        f_bad  = 'volume_writer_bad.mrc'
        f_good = 'volume_writer_good.mrc'
        f_ro   = 'volume_writer_readonly.bin'
        allocate(writer)
        call writer%new
        call make_volume(vol, 5)
        call writer%write(vol, f_good)
        open(newunit=ro_unit, file=f_ro%to_char(), access='stream', form='unformatted', status='replace', action='write')
        write(ro_unit) 1
        close(ro_unit)
        open(newunit=ro_unit, file=f_ro%to_char(), access='stream', form='unformatted', status='old', action='read')
        slot => writer%slots(2)
        allocate(slot%ioimg, slot%vol)
        call slot%vol%copy(vol)
        call slot%vol%open_volume_write(f_bad, slot%ioimg, own_unit, slot%first_byte)
        slot%fname = f_bad
        slot%funit = ro_unit
        slot%order = 2
        slot%busy  = .true.
        call writer%start_transfer(2)
        call writer%join_slot(2, io_stat)
        call assert_true(io_stat /= 0, 'a transfer that fails reaches the joiner as its status')
        call writer%join_slot(1, io_stat)
        call assert_int(0, io_stat, 'a sound transfer beside it gives zero')
        call assert_int(0, writer%npending(), 'both slots are free again')
        close(ro_unit)
        call writer%kill
        call vol%kill
        call del_file(f_bad)
        call del_file(f_good)
        call del_file(f_ro)
        call assert_true(.not. (file_exists(f_bad) .or. file_exists(f_good) .or. file_exists(f_ro)), 'the test leaves no file')
    end subroutine test_failed_transfer

end submodule simple_volume_writer_tester
