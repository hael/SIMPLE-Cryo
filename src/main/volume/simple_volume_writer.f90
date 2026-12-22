!@descr: volumes written beside the caller's work: the caller opens and closes each file, a thread a volume takes the statistics and transfers the voxels
! The runtime's opens, closes and lookups of files by name stay on the caller's thread: a writer thread computes the
! header's statistics and runs one transfer statement on a unit that is open already, both from a copy of the volume
! taken when it was handed over. The statistics are the image's own (rmsd), so the file is write's to the byte.
! The caller joins before anything reads, replaces or deletes a file it handed over. No more than VOLUME_WRITER_SLOTS
! volumes are pending: a further one first waits for the oldest.
module simple_volume_writer
use, intrinsic :: iso_c_binding,   only: c_ptr, c_loc, c_funloc, c_f_pointer, c_float
use, intrinsic :: iso_fortran_env, only: real64
use omp_lib,                       only: omp_get_wtime
use simple_defs,                   only: logfhandle
use simple_error,                  only: simple_exception
use simple_string,                 only: string
use simple_image,                  only: image
use simple_imgfile,                only: imgfile
use simple_posix,                  only: c_pthread_t, c_pthread_create, c_pthread_join
implicit none

public :: volume_writer, VOLUME_WRITER_SLOTS
public :: run_all_volume_writer_tests
private
#include "simple_local_flags.inc"

! the volumes that may be pending at once
integer, parameter :: VOLUME_WRITER_SLOTS = 8

! One pending volume: its open file, the volume as it was handed over, the transfer's status, its place in the
! order of handing over, and whether a thread transfers it
type :: write_slot
    type(imgfile), allocatable :: ioimg
    type(image),   allocatable :: vol
    type(string)               :: fname
    type(c_pthread_t)          :: thread
    integer(kind=8)            :: first_byte = 0_8
    real                       :: avg = 0., dev = 0., min_val = 0., max_val = 0.
    integer                    :: funit    = 0
    integer                    :: io_stat  = 0
    integer                    :: order    = 0
    logical                    :: busy     = .false.
    logical                    :: threaded = .false.
end type write_slot

type :: volume_writer
    private
    type(write_slot), pointer :: slots(:) => null() ! a pointer: a thread holds its slot's address
    integer                   :: nhanded  = 0
    real(real64)              :: waited   = 0._real64
  contains
    procedure          :: new
    procedure          :: write
    procedure          :: join
    procedure          :: npending
    procedure          :: seconds_waited
    procedure          :: kill
    procedure, private :: join_slot
    procedure, private :: start_transfer
end type volume_writer

interface
    module subroutine run_all_volume_writer_tests()
    end subroutine run_all_volume_writer_tests
end interface

contains

    subroutine new( self )
        class(volume_writer), intent(inout) :: self
        call self%kill
        allocate(self%slots(VOLUME_WRITER_SLOTS))
    end subroutine new

    ! The real-space volume vol to the MRC file fname, as vol%write(fname, del_if_exists=.true.) writes it: the file
    ! is opened here, the volume is copied and a thread does the rest from the copy. vol is the caller's at once
    subroutine write( self, vol, fname )
        class(volume_writer), intent(inout) :: self
        class(image),         intent(in)    :: vol
        class(string),        intent(in)    :: fname
        type(write_slot), pointer :: slot
        integer :: i, islot, io_stat
        if( .not. associated(self%slots) ) THROW_HARD('the writer was not made; write')
        islot = 0
        do i = 1, size(self%slots)
            if( .not. self%slots(i)%busy )then
                if( islot == 0 ) islot = i
                cycle
            endif
            ! a file has one transfer at a time: an earlier volume of this name is finished first
            if( self%slots(i)%fname%to_char() == fname%to_char() )then
                call self%join_slot(i, io_stat)
                if( io_stat /= 0 ) call report_failure(fname, io_stat)
                if( islot == 0 ) islot = i
            endif
        end do
        if( islot == 0 )then
            ! every slot is taken: the volume handed over first makes room
            islot = minloc(self%slots(:)%order, dim=1)
            call self%join_slot(islot, io_stat)
            if( io_stat /= 0 ) call report_failure(self%slots(islot)%fname, io_stat)
        endif
        slot => self%slots(islot)
        allocate(slot%ioimg, slot%vol)
        call slot%vol%copy(vol)
        call slot%vol%open_volume_write(fname, slot%ioimg, slot%funit, slot%first_byte)
        slot%fname   = fname
        slot%io_stat = 0
        self%nhanded = self%nhanded + 1
        slot%order   = self%nhanded
        slot%busy    = .true.
        call self%start_transfer(islot)
    end subroutine write

    ! Every pending volume finished and its file closed, in the order they were handed over. A transfer that failed
    ! stops the run here, with its file's name
    subroutine join( self )
        class(volume_writer), intent(inout) :: self
        integer :: i, islot, io_stat
        if( .not. associated(self%slots) ) return
        do i = 1, size(self%slots)
            if( .not. any(self%slots(:)%busy) ) exit
            islot = minloc(self%slots(:)%order, dim=1, mask=self%slots(:)%busy)
            call self%join_slot(islot, io_stat)
            if( io_stat /= 0 ) call report_failure(self%slots(islot)%fname, io_stat)
        end do
    end subroutine join

    integer function npending( self )
        class(volume_writer), intent(in) :: self
        npending = 0
        if( associated(self%slots) ) npending = count(self%slots(:)%busy)
    end function npending

    ! the seconds the caller has waited for transfers to end
    real(real64) function seconds_waited( self )
        class(volume_writer), intent(in) :: self
        seconds_waited = self%waited
    end function seconds_waited

    ! joins what is pending, then frees the slots; harmless on a writer that was not made
    subroutine kill( self )
        class(volume_writer), intent(inout) :: self
        if( .not. associated(self%slots) ) return
        call self%join
        deallocate(self%slots)
        self%slots   => null()
        self%nhanded =  0
        self%waited  =  0._real64
    end subroutine kill

    ! One slot's transfer ended, its file closed (the header goes last, as in write) and the slot freed; io_stat is
    ! the transfer's status. A free slot gives zero
    subroutine join_slot( self, islot, io_stat )
        class(volume_writer), intent(inout) :: self
        integer,              intent(in)    :: islot
        integer,              intent(out)   :: io_stat
        type(write_slot), pointer :: slot
        type(c_ptr)  :: retval
        real(real64) :: t0
        integer      :: rc
        io_stat = 0
        slot => self%slots(islot)
        if( .not. slot%busy ) return
        if( slot%threaded )then
            t0 = omp_get_wtime()
            rc = c_pthread_join(slot%thread, retval)
            self%waited = self%waited + (omp_get_wtime() - t0)
            if( rc /= 0 ) THROW_HARD('a writer thread could not be joined; '//slot%fname%to_char())
        endif
        io_stat = slot%io_stat
        call slot%ioimg%end_mrc_volume(slot%min_val, slot%max_val, slot%avg, slot%dev)
        call slot%ioimg%close
        call slot%vol%kill
        deallocate(slot%ioimg, slot%vol)
        slot%busy     = .false.
        slot%threaded = .false.
        slot%order    = huge(slot%order)
    end subroutine join_slot

    ! a thread for the slot's transfer; without one the caller transfers
    subroutine start_transfer( self, islot )
        class(volume_writer), intent(inout) :: self
        integer,              intent(in)    :: islot
        type(write_slot), pointer :: slot
        slot => self%slots(islot)
        slot%threaded = c_pthread_create(slot%thread, c_funloc(transfer_voxels), c_loc(slot)) == 0
        if( .not. slot%threaded ) call transfer_voxels(c_loc(slot))
    end subroutine start_transfer

    ! the thread's work: the header's statistics, then one transfer on the slot's open unit, its status left in the slot
    subroutine transfer_voxels( arg ) bind(c)
        type(c_ptr),        value   :: arg
        real(kind=c_float), pointer :: rmat(:,:,:)
        type(write_slot),   pointer :: slot
        integer :: ldim(3)
        call c_f_pointer(arg, slot)
        ldim = slot%vol%get_ldim()
        call slot%vol%get_rmat_ptr(rmat)
        call slot%vol%rmsd(slot%dev, mean=slot%avg)
        slot%min_val = minval(rmat(:ldim(1),:ldim(2),:ldim(3)))
        slot%max_val = maxval(rmat(:ldim(1),:ldim(2),:ldim(3)))
        write(unit=slot%funit, pos=slot%first_byte, iostat=slot%io_stat) rmat(:ldim(1),:ldim(2),:ldim(3))
    end subroutine transfer_voxels

    subroutine report_failure( fname, io_stat )
        class(string), intent(in) :: fname
        integer,       intent(in) :: io_stat
        write(logfhandle,'(A,I0,A)') '**ERROR(volume_writer): I/O error ', io_stat, ' when writing to: '//fname%to_char()
        THROW_HARD('a volume''s write beside the assembly failed: '//fname%to_char())
    end subroutine report_failure

end module simple_volume_writer
