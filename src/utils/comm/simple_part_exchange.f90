!@descr: the parts' contributions to their master, one pass of slots in shared memory or in files: written, sealed, read
! A pass has one slot per item and part. On shared memory the master lays the directory and every slot's header and
! field table out in the backing before dispatch; a writer fills its slot in place and publishes it by its status,
! written last; nothing reads a slot before its part's DONE. On files a writer fills a private copy and publishes it
! by renaming a temporary to its name, which the master deleted before dispatch, and a reader reads it back into
! one. Both sides check a slot's field table against their own layout, and a reader sees published lengths only.
module simple_part_exchange
use, intrinsic :: iso_c_binding,   only: c_f_pointer, c_char
use, intrinsic :: iso_fortran_env, only: int8, int32, int64, real32, real64
use simple_error,                  only: simple_exception
use simple_string,                 only: string
use simple_string_utils,           only: int2str
use simple_shared_memory,          only: shared_memory
use simple_part_layout,            only: part_layout, px_kind_bytes, px_sum, px_product, px_align, PX_I4, PX_I8, PX_R4,&
    &PX_R8, PX_C4, PX_CH, PX_HEADER_BYTES, PX_FIELD_BYTES
use simple_syslib,                 only: del_file, simple_atomic_replace, monotonic_ns
implicit none

public :: part_exchange, part_slot, exchange_bytes
private
#include "simple_local_flags.inc"

character(len=8), parameter :: SLOT_MAGIC = 'SPXSLOT1', DIR_MAGIC = 'SPXDIR01'
integer,          parameter :: PX_VERSION = 1
integer,          parameter :: STATUS_EMPTY = 0, STATUS_PUBLISHED = 1
integer(int64),   parameter :: DIR_HEADER_BYTES = 64, DIR_ROW_BYTES = 16
! a slot's header: magic, version, status, family, part, item, field count, run, generation, payload and used bytes
integer(int64),   parameter :: H_MAGIC = 0, H_VERSION = 8, H_STATUS = 12, H_FAMILY = 16, H_PART = 20, H_ITEM = 24
integer(int64),   parameter :: H_NFIELDS = 28, H_RUN = 32, H_GEN = 40, H_PAYLOAD = 48, H_USED = 56
! a row of the field table: id, kind, capacity, published length, offset in the payload
integer(int64),   parameter :: R_ID = 0, R_KIND = 4, R_CAP = 8, R_LEN = 16, R_OFF = 24
! the directory of a shared backing: magic, version, parts, items, run, generation (0: retired), bytes; a row per slot
integer(int64),   parameter :: D_MAGIC = 0, D_VERSION = 8, D_NPARTS = 12, D_NITEMS = 16, D_RUN = 24, D_GEN = 32
integer(int64),   parameter :: D_BYTES = 40

! one contribution: its image (in the shared backing, or a private copy for files) and its fields
type :: part_slot
    private
    type(shared_memory), pointer     :: img => null()        ! the memory the slot lies in
    type(shared_memory), pointer     :: own => null()        ! the private copy of a slot on files
    integer,             allocatable :: id(:), kind(:)
    integer(int64),      allocatable :: cap(:), off(:), len(:)
    integer(int64)                   :: so         = 0_int64 ! the slot's offset in its image
    integer(int64)                   :: payload    = 0_int64 ! the payload's offset in the slot
    integer(int64)                   :: run        = 0_int64
    integer(int64)                   :: generation = 0_int64
    integer                          :: nfields    = 0
    type(string)                     :: fname                ! files: the name a writer publishes to
    logical                          :: l_writer    = .false.
    logical                          :: l_published = .false.
    integer                          :: nread       = 0      ! last field available for a view
    character(len=:),    allocatable :: failure
  contains
    procedure :: i4
    procedure :: i8
    procedure :: r4
    procedure :: r8
    procedure :: c4
    procedure :: ch
    procedure :: get_len
    procedure :: set_len
    procedure :: bytes => published_bytes
    procedure :: publish
    procedure :: why => slot_why
    procedure :: kill => kill_slot
    procedure, private :: field_index
    procedure, private :: field_addr
end type part_slot

! one producing pass: the master's expected set and its carrier, or a worker's view of its JOB's exchange
type :: part_exchange
    private
    type(shared_memory), pointer     :: backing => null() ! borrowed: the pool's, or the lane's mapping for one JOB
    type(part_layout),   allocatable :: layouts(:,:)      ! the master's expected set (item, part)
    type(string),        allocatable :: fnames(:,:)
    integer(int64)                   :: run        = 0_int64
    integer(int64)                   :: generation = 0_int64
    integer                          :: nparts     = 0
    integer                          :: nitems     = 0
    character(len=:),    allocatable :: failure
  contains
    procedure :: begin_pass
    procedure :: seal
    procedure :: finish_pass
    procedure :: job_text
    procedure :: adopt
    procedure :: create_slot
    procedure :: open_slot
    procedure :: is_shared
    procedure :: why
    procedure :: kill
    procedure, private :: fail
    procedure, private :: slot_row
end type part_exchange

contains

    ! ================================================================================================
    ! THE PASS
    ! ================================================================================================

    ! the bytes of a shared backing for layouts (item, part): the directory and every slot; -1 for an invalid layout
    integer(int64) function exchange_bytes( layouts )
        type(part_layout), intent(in) :: layouts(:,:)
        integer :: ip, it
        exchange_bytes = dir_bytes(size(layouts))
        do ip = 1, size(layouts, 2)
            do it = 1, size(layouts, 1)
                exchange_bytes = px_sum(exchange_bytes, layouts(it,ip)%slot_bytes())
                if( exchange_bytes < 0_int64 ) return
            enddo
        enddo
    end function exchange_bytes

    ! The master's start of a pass of layouts and fnames (item, part). On a shared backing (associated, of exactly
    ! exchange_bytes): a new generation, its directory and every slot's empty header and field table, the generation
    ! written last; on files (backing null): every expected name and its temporary deleted
    subroutine begin_pass( self, layouts, fnames, backing, ok )
        class(part_exchange),          intent(inout) :: self
        type(part_layout),             intent(in)    :: layouts(:,:)
        type(string),                  intent(in)    :: fnames(:,:)
        type(shared_memory), pointer,  intent(in)    :: backing
        logical,             optional, intent(out)   :: ok
        integer(int8), pointer :: d(:)
        integer(int64) :: nbytes, so, sb
        integer        :: ip, it, islot
        if( present(ok) ) ok = .true.
        call self%finish_pass()
        if( size(layouts, 1) < 1 .or. size(layouts, 2) < 1 .or. any(shape(fnames) /= shape(layouts)) )then
            call self%fail('a pass needs a layout and a name for every item of every part', ok)
            return
        endif
        do ip = 1, size(layouts, 2)
            do it = 1, size(layouts, 1)
                if( layouts(it,ip)%is_valid() ) cycle
                call self%fail('the layout of part '//int2str(ip)//', item '//int2str(it)//' is invalid (a field '//&
                    &'repeated, of an unknown kind or overflowing)', ok)
                return
            enddo
        enddo
        if( associated(backing) )then
            nbytes = exchange_bytes(layouts)
            if( .not. backing%is_shared() .or. backing%bytes() /= nbytes )then
                call self%fail('the backing holds '//int2str_8(backing%bytes())//' bytes; the pass needs '//&
                    &int2str_8(nbytes)//' shared', ok)
                return
            endif
        endif
        self%layouts = layouts
        self%fnames  = fnames
        self%nitems  = size(layouts, 1)
        self%nparts  = size(layouts, 2)
        if( .not. associated(backing) )then
            do ip = 1, self%nparts
                do it = 1, self%nitems
                    call del_file(self%fnames(it,ip))
                    call del_file(self%fnames(it,ip)//'.tmp')
                enddo
            enddo
            return
        endif
        self%backing    => backing
        self%generation = self%generation + 1_int64
        if( self%run == 0_int64 ) self%run = max(1_int64, monotonic_ns())
        d => backing%view(0_int64, dir_bytes(self%nparts * self%nitems))
        call put_i8(d, D_GEN, 0_int64)
        call put_tag(d, D_MAGIC, DIR_MAGIC)
        call put_i4(d, D_VERSION, PX_VERSION)
        call put_i4(d, D_NPARTS, self%nparts)
        call put_i4(d, D_NITEMS, self%nitems)
        call put_i8(d, D_RUN, self%run)
        call put_i8(d, D_BYTES, nbytes)
        so = size(d, kind=int64)
        do ip = 1, self%nparts
            do it = 1, self%nitems
                islot = (ip - 1) * self%nitems + it
                sb    = layouts(it,ip)%slot_bytes()
                call put_i8(d, DIR_HEADER_BYTES + DIR_ROW_BYTES * int(islot - 1, int64), so)
                call put_i8(d, DIR_HEADER_BYTES + DIR_ROW_BYTES * int(islot - 1, int64) + 8_int64, sb)
                call write_record(backing%view(so, layouts(it,ip)%table_bytes()), layouts(it,ip), ip, it, self%run,&
                    &self%generation)
                so = so + sb
            enddo
        enddo
        call put_i8(d, D_GEN, self%generation)
    end subroutine begin_pass

    ! every expected slot published once, by this pass, to the expected layout, within its capacities (and on files
    ! of exactly its size); the first defect fails
    subroutine seal( self, ok )
        class(part_exchange), intent(inout) :: self
        logical, optional,    intent(out)   :: ok
        character(len=:), allocatable :: reason
        type(part_slot)   :: slot
        type(part_layout) :: layout
        type(string)      :: fname
        integer           :: ip, it
        if( present(ok) ) ok = .true.
        if( .not. allocated(self%layouts) )then
            call self%fail('no pass to seal', ok)
            return
        endif
        do ip = 1, self%nparts
            do it = 1, self%nitems
                layout = self%layouts(it,ip)
                fname  = self%fnames(it,ip)
                !$omp critical(px_slot_files)
                call inspect(self, ip, it, layout, fname, slot, .false., reason)
                !$omp end critical(px_slot_files)
                call slot%kill()
                if( len(reason) > 0 )then
                    call self%fail(reason, ok)
                    return
                endif
            enddo
        enddo
    end subroutine seal

    ! the end of the master's pass: on files every expected name and temporary deleted, on shared memory its own
    ! generation retired (a writer still holding it publishes nothing); the backing is no longer borrowed
    subroutine finish_pass( self )
        class(part_exchange), intent(inout) :: self
        integer(int8), pointer :: d(:)
        integer :: ip, it
        if( allocated(self%layouts) )then
            if( associated(self%backing) )then
                d => self%backing%view(0_int64, DIR_HEADER_BYTES)
                if( associated(d) )then
                    if( get_i8(d, D_RUN) == self%run .and. get_i8(d, D_GEN) == self%generation ) call put_i8(d, D_GEN, 0_int64)
                endif
            else
                do ip = 1, self%nparts
                    do it = 1, self%nitems
                        call del_file(self%fnames(it,ip))
                        call del_file(self%fnames(it,ip)//'.tmp')
                    enddo
                enddo
            endif
            deallocate(self%layouts, self%fnames)
        endif
        self%backing => null()
        self%nparts  = 0
        self%nitems  = 0
    end subroutine finish_pass

    ! the identity a JOB carries to a lane on a shared backing: run, generation and bytes; blank on files
    function job_text( self ) result( text )
        class(part_exchange), intent(in) :: self
        character(len=:), allocatable :: text
        character(len=80) :: buf
        text = ''
        if( .not. associated(self%backing) ) return
        write(buf,'(a,i0,1x,i0,1x,i0)') 'px ', self%run, self%generation, self%backing%bytes()
        text = trim(buf)
    end function job_text

    ! a worker's exchange for its JOB: the identity text and the backing the lane mapped for it, which must hold
    ! that run's live generation. Blank text, or a backing not given: files
    subroutine adopt( self, text, backing, ok )
        class(part_exchange),          intent(inout) :: self
        character(len=*),              intent(in)    :: text
        type(shared_memory), pointer,  intent(in)    :: backing
        logical,             optional, intent(out)   :: ok
        integer(int8), pointer :: d(:)
        integer(int64) :: run, generation, nbytes
        integer        :: ios
        if( present(ok) ) ok = .true.
        call self%kill()
        if( len_trim(text) == 0 ) return
        if( index(text, 'px ') /= 1 .or. .not. associated(backing) )then
            call self%fail('a JOB''s exchange without its backing: '//trim(text), ok)
            return
        endif
        read(text(4:), *, iostat=ios) run, generation, nbytes
        if( ios /= 0 )then
            call self%fail('a malformed exchange identity: '//trim(text), ok)
            return
        endif
        d => backing%view(0_int64, DIR_HEADER_BYTES)
        if( .not. associated(d) .or. backing%bytes() /= nbytes )then
            call self%fail('the backing mapped for the JOB is not of its size', ok)
            return
        endif
        if( get_tag(d, D_MAGIC) /= DIR_MAGIC .or. get_i4(d, D_VERSION) /= PX_VERSION .or. get_i8(d, D_RUN) /= run .or.&
            &get_i8(d, D_GEN) /= generation .or. get_i8(d, D_BYTES) /= nbytes )then
            call self%fail('the backing does not hold the JOB''s run and generation '//trim(text), ok)
            return
        endif
        self%backing    => backing
        self%run        = run
        self%generation = generation
        self%nparts     = get_i4(d, D_NPARTS)
        self%nitems     = get_i4(d, D_NITEMS)
    end subroutine adopt

    ! a slot to write item of part: in place on a shared backing (empty, of this generation and of layout), else a
    ! private copy published to fname; its views are at capacity and every length starts at it
    subroutine create_slot( self, part, item, layout, fname, slot, ok )
        class(part_exchange), intent(inout) :: self
        integer,              intent(in)    :: part, item
        type(part_layout),    intent(in)    :: layout
        class(string),        intent(in)    :: fname
        type(part_slot),      intent(inout) :: slot
        logical, optional,    intent(out)   :: ok
        character(len=:), allocatable :: reason
        logical :: l_ok
        if( present(ok) ) ok = .true.
        call slot%kill()
        if( .not. layout%is_valid() )then
            call self%fail('the layout of part '//int2str(part)//', item '//int2str(item)//' is invalid', ok)
            return
        endif
        if( associated(self%backing) )then
            !$omp critical(px_slot_files)
            call inspect(self, part, item, layout, fname, slot, .true., reason)
            !$omp end critical(px_slot_files)
            if( len(reason) > 0 )then
                call self%fail(reason, ok)
                return
            endif
        else
            allocate(slot%own)
            call slot%own%new_private(layout%slot_bytes(), l_ok)
            if( .not. l_ok )then
                deallocate(slot%own)
                call self%fail('no memory for a slot of '//int2str_8(layout%slot_bytes())//' bytes', ok)
                return
            endif
            slot%img => slot%own
            call write_record(slot%img%view(0_int64, layout%table_bytes()), layout, part, item, 0_int64, 0_int64)
            call take_table(slot, layout, 0_int64)
            slot%fname = fname
        endif
        slot%nread    = slot%nfields
        slot%len      = slot%cap
        slot%l_writer = .true.
    end subroutine create_slot

    ! a published slot to read item of part, checked against layout: in place on a shared backing, else read from
    ! fname into a private copy; its views are at the published lengths. through: read only through this field id,
    ! keeping the published lengths of all fields and checking the entire record size
    subroutine open_slot( self, part, item, layout, fname, slot, ok, through )
        class(part_exchange), intent(inout) :: self
        integer,              intent(in)    :: part, item
        type(part_layout),    intent(in)    :: layout
        class(string),        intent(in)    :: fname
        type(part_slot),      intent(inout) :: slot
        logical, optional,    intent(out)   :: ok
        integer, optional,    intent(in)    :: through
        character(len=:), allocatable :: reason
        integer :: nread
        if( present(ok) ) ok = .true.
        nread = layout%nfields()
        if( present(through) )then
            nread = layout%index_of(through)
            if( nread == 0 )then
                call slot%kill()
                call self%fail('no field '//int2str(through)//' in the layout', ok)
                return
            endif
        endif
        !$omp critical(px_slot_files)
        call inspect(self, part, item, layout, fname, slot, .false., reason, nread)
        !$omp end critical(px_slot_files)
        if( len(reason) > 0 )then
            call slot%kill()
            call self%fail(reason, ok)
            return
        endif
        slot%nread = nread
    end subroutine open_slot

    ! whether the pass, or the JOB's exchange, is on shared memory
    logical function is_shared( self )
        class(part_exchange), intent(in) :: self
        is_shared = associated(self%backing)
    end function is_shared

    ! the reason of the last failure
    function why( self ) result( reason )
        class(part_exchange), intent(in) :: self
        character(len=:), allocatable :: reason
        reason = ''
        if( allocated(self%failure) ) reason = self%failure
    end function why

    ! the pass finished and the run's identity forgotten; harmless when repeated
    subroutine kill( self )
        class(part_exchange), intent(inout) :: self
        call self%finish_pass()
        self%run        = 0_int64
        self%generation = 0_int64
        if( allocated(self%failure) ) deallocate(self%failure)
    end subroutine kill

    ! the failure why kept (readers of one exchange may fail at once), then given as ok or stopping the program
    subroutine fail( self, why, ok )
        class(part_exchange), intent(inout) :: self
        character(len=*),     intent(in)    :: why
        logical, optional,    intent(out)   :: ok
        !$omp critical(px_failure)
        self%failure = why
        !$omp end critical(px_failure)
        if( present(ok) )then
            ok = .false.
        else
            THROW_HARD(why)
        endif
    end subroutine fail

    ! the offset and bytes of the slot of item of part in the backing's directory; .false. outside it
    logical function slot_row( self, part, item, so, sb ) result( l_in )
        class(part_exchange), intent(in)  :: self
        integer,              intent(in)  :: part, item
        integer(int64),       intent(out) :: so, sb
        integer(int8), pointer :: d(:)
        integer :: islot
        so   = -1_int64
        sb   = -1_int64
        l_in = .false.
        if( part < 1 .or. part > self%nparts .or. item < 1 .or. item > self%nitems ) return
        islot = (part - 1) * self%nitems + item
        d => self%backing%view(0_int64, dir_bytes(self%nparts * self%nitems))
        if( .not. associated(d) ) return
        so = get_i8(d, DIR_HEADER_BYTES + DIR_ROW_BYTES * int(islot - 1, int64))
        sb = get_i8(d, DIR_HEADER_BYTES + DIR_ROW_BYTES * int(islot - 1, int64) + 8_int64)
        l_in = so >= size(d, kind=int64) .and. sb > 0_int64 .and. so <= self%backing%bytes() - sb
    end function slot_row

    ! The slot of item of part checked against layout and opened in slot: in place on a shared backing (empty for a
    ! writer, published for a reader), else the file fname (header, table, exact size; its first nread fields into
    ! a private copy). reason: blank, or why it fails; the exchange itself is only read. The caller holds the slots'
    ! lock: a returned string's length is static with gfortran, and a read must not meet another thread's open or close
    subroutine inspect( self, part, item, layout, fname, slot, l_writer, reason, nread )
        class(part_exchange),          intent(in)    :: self
        integer,                       intent(in)    :: part, item
        type(part_layout),             intent(in)    :: layout
        class(string),                 intent(in)    :: fname
        type(part_slot),               intent(inout) :: slot
        logical,                       intent(in)    :: l_writer
        character(len=:), allocatable, intent(out)   :: reason
        integer,          optional,    intent(in)    :: nread
        integer(int8),    pointer     :: b(:)
        character(len=:), allocatable :: name
        integer(int64) :: so, sb, fsize
        integer        :: funit, ios
        integer        :: nf
        logical        :: l_exists
        reason = ''
        call slot%kill()
        if( associated(self%backing) )then
            if( .not. self%slot_row(part, item, so, sb) )then
                reason = slot_name(part, item)//' lies outside the exchange''s directory'
                return
            endif
            if( sb /= layout%slot_bytes() )then
                reason = slot_name(part, item)//': the slot holds '//int2str_8(sb)//' bytes, the layout '//&
                    &int2str_8(layout%slot_bytes())
                return
            endif
            b => self%backing%view(0_int64, DIR_HEADER_BYTES)
            if( get_i8(b, D_RUN) /= self%run .or. get_i8(b, D_GEN) /= self%generation )then
                reason = slot_name(part, item)//': the exchange''s generation '//int2str_8(self%generation)//' is not live'
                return
            endif
            b => self%backing%view(so, layout%table_bytes())
            reason = check_record(b, layout, part, item, self%run, self%generation, l_writer)
            if( len(reason) > 0 )then
                reason = slot_name(part, item)//': '//reason
                return
            endif
            slot%img => self%backing
            call take_table(slot, layout, so)
            slot%run = self%run
            slot%generation = self%generation
        else
            name = fname%to_char()
            ios  = 1
            fsize = -1_int64
            inquire(file=name, exist=l_exists, size=fsize)
            if( l_exists ) open(newunit=funit, file=name, status='old', action='read', access='stream', iostat=ios)
            if( .not. l_exists )then
                reason = slot_name(part, item)//': '//name//' is missing'
                return
            endif
            if( ios /= 0 )then
                reason = slot_name(part, item)//': '//name//' cannot be opened'
                return
            endif
            nf = 0
            if( present(nread) ) nf = nread
            reason = read_slot_file(funit, fsize, layout, part, item, slot, nf)
            close(funit)
            if( len(reason) > 0 )then
                reason = slot_name(part, item)//' ('//name//'): '//reason
                call slot%kill()
            endif
        endif
    end subroutine inspect

    ! a slot's name in a reason
    function slot_name( part, item ) result( str )
        integer, intent(in) :: part, item
        character(len=:), allocatable :: str
        str = 'part '//int2str(part)//', item '//int2str(item)
    end function slot_name

    ! The slot of a file open on funit (fsize bytes) read into a private copy: its header and table checked against
    ! layout, part and item, its exact size, and the first nread fields (zero for a seal);
    ! the reason it fails, blank when it holds. The caller opens and closes the unit
    function read_slot_file( funit, fsize, layout, part, item, slot, nread ) result( reason )
        integer,           intent(in)    :: funit, part, item
        integer(int64),    intent(in)    :: fsize
        type(part_layout), intent(in)    :: layout
        type(part_slot),   intent(inout) :: slot
        integer,           intent(in)    :: nread
        character(len=:), allocatable :: reason
        integer(int8),    pointer     :: b(:)
        integer(int64) :: expected, nbytes, cap, off
        integer        :: i, ios, id, kind
        logical        :: l_mem
        nbytes = record_bytes(layout)
        if( nread > 0 )then
            call layout%field(nread, id, kind, cap, off)
            nbytes = layout%table_bytes() + off + cap * int(px_kind_bytes(kind), int64)
        endif
        allocate(slot%own)
        call slot%own%new_private(nbytes, l_mem)
        if( .not. l_mem )then
            deallocate(slot%own)
            reason = 'no memory for a slot of '//int2str_8(nbytes)//' bytes'
            return
        endif
        slot%img => slot%own
        b => slot%img%view(0_int64, record_bytes(layout))
        call read_bytes(funit, b, size(b, kind=int64), ios)
        if( ios /= 0 )then
            reason = 'shorter than its header'
            return
        endif
        reason = check_record(b, layout, part, item, 0_int64, 0_int64, .false.)
        if( len(reason) > 0 ) return
        call take_table(slot, layout, 0_int64)
        expected = record_bytes(layout)
        do i = 1, slot%nfields
            expected = expected + slot%len(i) * int(px_kind_bytes(slot%kind(i)), int64)
        enddo
        if( fsize /= expected )then
            reason = int2str_8(fsize)//' bytes, its header names '//int2str_8(expected)
            return
        endif
        do i = 1, nread
            if( slot%len(i) == 0_int64 ) cycle
            b => slot%img%view(slot%payload + slot%off(i), slot%len(i) * int(px_kind_bytes(slot%kind(i)), int64))
            call read_bytes(funit, b, size(b, kind=int64), ios)
            if( ios /= 0 )then
                reason = 'the payload could not be read'
                return
            endif
        enddo
    end function read_slot_file

    ! ================================================================================================
    ! THE SLOT
    ! ================================================================================================

    ! the views of field id: a writer's at capacity, a reader's at the published length
    function i4( self, id ) result( p )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        integer(int32), pointer :: p(:)
        integer :: i
        i = self%field_index(id, PX_I4)
        call c_f_pointer(self%field_addr(i), p, [self%get_len(id)])
    end function i4

    function i8( self, id ) result( p )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        integer(int64), pointer :: p(:)
        integer :: i
        i = self%field_index(id, PX_I8)
        call c_f_pointer(self%field_addr(i), p, [self%get_len(id)])
    end function i8

    function r4( self, id ) result( p )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        real(real32), pointer :: p(:)
        integer :: i
        i = self%field_index(id, PX_R4)
        call c_f_pointer(self%field_addr(i), p, [self%get_len(id)])
    end function r4

    function r8( self, id ) result( p )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        real(real64), pointer :: p(:)
        integer :: i
        i = self%field_index(id, PX_R8)
        call c_f_pointer(self%field_addr(i), p, [self%get_len(id)])
    end function r8

    function c4( self, id ) result( p )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        complex(real32), pointer :: p(:)
        integer :: i
        i = self%field_index(id, PX_C4)
        call c_f_pointer(self%field_addr(i), p, [self%get_len(id)])
    end function c4

    function ch( self, id ) result( p )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        character(kind=c_char, len=1), pointer :: p(:)
        integer :: i
        i = self%field_index(id, PX_CH)
        call c_f_pointer(self%field_addr(i), p, [self%get_len(id)])
    end function ch

    ! the length of field id: a writer's as set (its capacity until set_len), a reader's as published
    integer(int64) function get_len( self, id )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id
        get_len = self%len(self%field_index(id, 0))
    end function get_len

    ! a writer's length of field id, 0 <= n <= its capacity
    subroutine set_len( self, id, n, ok )
        class(part_slot),  intent(inout) :: self
        integer,           intent(in)    :: id
        integer(int64),    intent(in)    :: n
        logical, optional, intent(out)   :: ok
        integer :: i
        if( present(ok) ) ok = .true.
        i = self%field_index(id, 0)
        if( .not. self%l_writer .or. self%l_published .or. n < 0_int64 .or. n > self%cap(i) )then
            self%failure = 'field '//int2str(id)//' cannot take '//int2str_8(n)//' elements: capacity '//&
                &int2str_8(self%cap(i))
            if( present(ok) )then
                ok = .false.
            else
                THROW_HARD(self%failure)
            endif
            return
        endif
        self%len(i) = n
    end subroutine set_len

    ! the bytes of the contribution as a file holds it: its header, field table and the elements of its lengths
    integer(int64) function published_bytes( self )
        class(part_slot), intent(in) :: self
        integer :: i
        published_bytes = int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(self%nfields, int64)
        do i = 1, self%nfields
            published_bytes = published_bytes + self%len(i) * int(px_kind_bytes(self%kind(i)), int64)
        enddo
    end function published_bytes

    ! The writer's contribution made visible: on shared memory its lengths, then its status (refused when another
    ! writer published it or its generation is no longer live); on files the header, the table and each field's
    ! valid elements to fname.tmp, renamed to fname in place of what a stopped attempt at the part left there
    subroutine publish( self, ok )
        class(part_slot),  intent(inout) :: self
        logical, optional, intent(out)   :: ok
        integer(int8), pointer :: b(:), d(:), f(:)
        integer(int64) :: used, nbytes
        integer        :: i, funit, ios
        character(len=:), allocatable :: tmp
        if( present(ok) ) ok = .true.
        if( .not. self%l_writer .or. self%l_published )then
            call fail_slot('the slot is not open for writing, or is published already')
            return
        endif
        b => self%img%view(self%so, int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(self%nfields, int64))
        if( .not. associated(self%own) )then
            d => self%img%view(0_int64, DIR_HEADER_BYTES)
            if( get_i4(b, H_STATUS) /= STATUS_EMPTY .or. get_i8(b, H_RUN) /= self%run .or.&
                &get_i8(d, D_RUN) /= self%run .or. get_i8(b, H_GEN) /= self%generation .or.&
                &get_i8(d, D_GEN) /= self%generation )then
                call fail_slot('the slot was published by another writer or its generation was retired')
                return
            endif
        endif
        used = 0_int64
        do i = 1, self%nfields
            call put_i8(b, int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(i - 1, int64) + R_LEN, self%len(i))
            used = used + self%len(i) * int(px_kind_bytes(self%kind(i)), int64)
        enddo
        call put_i8(b, H_USED, used)
        call put_i4(b, H_STATUS, STATUS_PUBLISHED)
        if( .not. associated(self%own) )then
            self%l_published = .true.
            return
        endif
        tmp = self%fname%to_char()//'.tmp'
        !$omp critical(px_slot_files)
        open(newunit=funit, file=tmp, status='replace', action='write', access='stream', iostat=ios)
        !$omp end critical(px_slot_files)
        if( ios /= 0 )then
            call fail_slot(tmp//' cannot be opened for writing')
            return
        endif
        call write_bytes(funit, b, size(b, kind=int64), ios)
        do i = 1, self%nfields
            if( ios /= 0 ) exit
            nbytes = self%len(i) * int(px_kind_bytes(self%kind(i)), int64)
            if( nbytes == 0_int64 ) cycle
            f => self%img%view(self%payload + self%off(i), nbytes)
            call write_bytes(funit, f, nbytes, ios)
        enddo
        !$omp critical(px_slot_files)
        if( ios == 0 )then
            close(funit, iostat=ios)
        else
            close(funit, status='delete', iostat=i)
        endif
        if( ios == 0 ) call simple_atomic_replace(tmp, self%fname, ios)
        if( ios /= 0 ) call del_file(tmp)
        !$omp end critical(px_slot_files)
        if( ios /= 0 )then
            call fail_slot(tmp//' could not be written or renamed to its name')
            return
        endif
        self%l_published = .true.

    contains

        subroutine fail_slot( why )
            character(len=*), intent(in) :: why
            self%failure = why
            if( present(ok) )then
                ok = .false.
            else
                THROW_HARD(why)
            endif
        end subroutine fail_slot

    end subroutine publish

    function slot_why( self ) result( reason )
        class(part_slot), intent(in) :: self
        character(len=:), allocatable :: reason
        reason = ''
        if( allocated(self%failure) ) reason = self%failure
    end function slot_why

    ! the views released: a private copy freed, a shared slot no longer referred to; harmless when repeated
    subroutine kill_slot( self )
        class(part_slot), intent(inout) :: self
        if( associated(self%own) )then
            call self%own%kill()
            deallocate(self%own)
        endif
        self%own => null()
        self%img => null()
        if( allocated(self%id)   ) deallocate(self%id)
        if( allocated(self%kind) ) deallocate(self%kind)
        if( allocated(self%cap)  ) deallocate(self%cap)
        if( allocated(self%off)  ) deallocate(self%off)
        if( allocated(self%len)  ) deallocate(self%len)
        if( allocated(self%failure) ) deallocate(self%failure)
        call self%fname%kill()
        self%so          = 0_int64
        self%payload     = 0_int64
        self%run         = 0_int64
        self%generation  = 0_int64
        self%nfields     = 0
        self%l_writer    = .false.
        self%l_published = .false.
        self%nread       = 0
    end subroutine kill_slot

    ! the position of field id, of kind (0: any, a length; else a view); a field that is not there, of another kind or
    ! a view beyond the last field read stops the program
    integer function field_index( self, id, kind ) result( i )
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: id, kind
        do i = 1, self%nfields
            if( self%id(i) == id ) exit
        enddo
        if( i > self%nfields .or. .not. associated(self%img) ) THROW_HARD('no field '//int2str(id)//' in the slot')
        if( kind > 0 .and. self%kind(i) /= kind ) THROW_HARD('field '//int2str(id)//' is of another kind')
        if( kind > 0 .and. i > self%nread ) THROW_HARD('no view of an unread field')
    end function field_index

    ! the address of field i's first element; for a field of no element, the slot's own start
    function field_addr( self, i ) result( p )
        use, intrinsic :: iso_c_binding, only: c_ptr
        class(part_slot), intent(in) :: self
        integer,          intent(in) :: i
        type(c_ptr) :: p
        if( self%len(i) > 0_int64 .or. (self%l_writer .and. self%cap(i) > 0_int64) )then
            p = self%img%ptr(self%so + self%payload + self%off(i))
        else
            p = self%img%ptr(self%so)
        endif
    end function field_addr

    ! ================================================================================================
    ! THE RECORDS
    ! ================================================================================================

    ! a slot's empty header and field table for layout in b
    subroutine write_record( b, layout, part, item, run, generation )
        integer(int8),     intent(inout) :: b(:)
        type(part_layout), intent(in)    :: layout
        integer,           intent(in)    :: part, item
        integer(int64),    intent(in)    :: run, generation
        integer(int64) :: cap, off, row
        integer        :: i, id, kind
        call put_tag(b, H_MAGIC, SLOT_MAGIC)
        call put_i4(b, H_VERSION, PX_VERSION)
        call put_i4(b, H_STATUS,  STATUS_EMPTY)
        call put_i4(b, H_FAMILY,  layout%get_family())
        call put_i4(b, H_PART,    part)
        call put_i4(b, H_ITEM,    item)
        call put_i4(b, H_NFIELDS, layout%nfields())
        call put_i8(b, H_RUN,     run)
        call put_i8(b, H_GEN,     generation)
        call put_i8(b, H_PAYLOAD, layout%payload_bytes())
        call put_i8(b, H_USED,    0_int64)
        do i = 1, layout%nfields()
            call layout%field(i, id, kind, cap, off)
            row = int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(i - 1, int64)
            call put_i4(b, row + R_ID,   id)
            call put_i4(b, row + R_KIND, kind)
            call put_i8(b, row + R_CAP,  cap)
            call put_i8(b, row + R_LEN,  0_int64)
            call put_i8(b, row + R_OFF,  off)
        enddo
    end subroutine write_record

    ! the reasons a slot's header and table in b do not hold for layout, part, item, run and generation: empty for
    ! a writer, published within capacity and consistent for a reader; blank when they hold
    function check_record( b, layout, part, item, run, generation, l_writer ) result( reason )
        integer(int8),     intent(in) :: b(:)
        type(part_layout), intent(in) :: layout
        integer,           intent(in) :: part, item
        integer(int64),    intent(in) :: run, generation
        logical,           intent(in) :: l_writer
        character(len=:), allocatable :: reason
        integer(int64) :: cap, off, row, used, length
        integer        :: i, id, kind, status
        reason = ''
        if( get_tag(b, H_MAGIC) /= SLOT_MAGIC )then
            reason = 'not a slot'
        else if( get_i4(b, H_VERSION) /= PX_VERSION )then
            reason = 'format version '//int2str(get_i4(b, H_VERSION))//', expected '//int2str(PX_VERSION)
        else if( get_i4(b, H_FAMILY) /= layout%get_family() )then
            reason = 'family '//int2str(get_i4(b, H_FAMILY))//', expected '//int2str(layout%get_family())
        else if( get_i4(b, H_PART) /= part .or. get_i4(b, H_ITEM) /= item )then
            reason = 'it holds part '//int2str(get_i4(b, H_PART))//', item '//int2str(get_i4(b, H_ITEM))
        else if( get_i8(b, H_RUN) /= run .or. get_i8(b, H_GEN) /= generation )then
            reason = 'run '//int2str_8(get_i8(b, H_RUN))//', generation '//int2str_8(get_i8(b, H_GEN))//', expected '//&
                &int2str_8(run)//', '//int2str_8(generation)
        else if( get_i4(b, H_NFIELDS) /= layout%nfields() .or. get_i8(b, H_PAYLOAD) /= layout%payload_bytes() )then
            reason = 'its field table is not of the layout'
        endif
        if( len(reason) > 0 ) return
        status = get_i4(b, H_STATUS)
        if( l_writer .and. status /= STATUS_EMPTY )then
            reason = 'published already'
            return
        endif
        if( .not. l_writer .and. status /= STATUS_PUBLISHED )then
            reason = 'not published'
            return
        endif
        used = 0_int64
        do i = 1, layout%nfields()
            call layout%field(i, id, kind, cap, off)
            row    = int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(i - 1, int64)
            length = get_i8(b, row + R_LEN)
            if( get_i4(b, row + R_ID) /= id .or. get_i4(b, row + R_KIND) /= kind .or. get_i8(b, row + R_CAP) /= cap .or.&
                &get_i8(b, row + R_OFF) /= off )then
                reason = 'field '//int2str(i)//' is not of the layout'
                return
            endif
            if( length < 0_int64 .or. length > cap )then
                reason = 'field '//int2str(id)//' holds '//int2str_8(length)//' elements beyond its capacity '//int2str_8(cap)
                return
            endif
            used = used + length * int(px_kind_bytes(kind), int64)
        enddo
        if( .not. l_writer .and. used /= get_i8(b, H_USED) ) reason = 'its used bytes do not add up'
    end function check_record

    ! the slot's table from layout and its lengths from the record at offset so of its image
    subroutine take_table( slot, layout, so )
        type(part_slot),   intent(inout) :: slot
        type(part_layout), intent(in)    :: layout
        integer(int64),    intent(in)    :: so
        integer(int8), pointer :: b(:)
        integer :: i
        slot%so      = so
        slot%payload = layout%table_bytes()
        slot%nfields = layout%nfields()
        allocate(slot%id(slot%nfields), slot%kind(slot%nfields), slot%cap(slot%nfields), slot%off(slot%nfields),&
            &slot%len(slot%nfields))
        b => slot%img%view(so, record_bytes(layout))
        do i = 1, slot%nfields
            call layout%field(i, slot%id(i), slot%kind(i), slot%cap(i), slot%off(i))
            slot%len(i) = get_i8(b, int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(i - 1, int64) + R_LEN)
        enddo
    end subroutine take_table

    ! the header and table of layout as a file holds them, unaligned
    integer(int64) function record_bytes( layout )
        type(part_layout), intent(in) :: layout
        record_bytes = int(PX_HEADER_BYTES, int64) + int(PX_FIELD_BYTES, int64) * int(layout%nfields(), int64)
    end function record_bytes

    ! the directory of nslots slots: its header and rows, aligned
    integer(int64) function dir_bytes( nslots )
        integer, intent(in) :: nslots
        dir_bytes = px_align(px_sum(DIR_HEADER_BYTES, px_product(DIR_ROW_BYTES, int(nslots, int64))))
    end function dir_bytes

    ! ---- a record's bytes on a stream unit: explicit-shape arrays, which the runtime moves as one block where it moves
    ! a pointer array element by element ----

    subroutine write_bytes( funit, b, n, ios )
        integer,        intent(in)  :: funit
        integer(int64), intent(in)  :: n
        integer(int8),  intent(in)  :: b(n)
        integer,        intent(out) :: ios
        write(funit, iostat=ios) b
    end subroutine write_bytes

    subroutine read_bytes( funit, b, n, ios )
        integer,        intent(in)    :: funit
        integer(int64), intent(in)    :: n
        integer(int8),  intent(inout) :: b(n)
        integer,        intent(out)   :: ios
        read(funit, iostat=ios) b
    end subroutine read_bytes

    ! ---- fixed-width values at byte offsets ----

    subroutine put_i4( b, off, v )
        integer(int8),  intent(inout) :: b(:)
        integer(int64), intent(in)    :: off
        integer,        intent(in)    :: v
        b(off+1:off+4) = transfer(int(v, int32), b(1:4))
    end subroutine put_i4

    pure integer function get_i4( b, off )
        integer(int8),  intent(in) :: b(:)
        integer(int64), intent(in) :: off
        get_i4 = int(transfer(b(off+1:off+4), 0_int32))
    end function get_i4

    subroutine put_i8( b, off, v )
        integer(int8),  intent(inout) :: b(:)
        integer(int64), intent(in)    :: off
        integer(int64), intent(in)    :: v
        b(off+1:off+8) = transfer(v, b(1:8))
    end subroutine put_i8

    pure integer(int64) function get_i8( b, off )
        integer(int8),  intent(in) :: b(:)
        integer(int64), intent(in) :: off
        get_i8 = transfer(b(off+1:off+8), 0_int64)
    end function get_i8

    subroutine put_tag( b, off, tag )
        integer(int8),    intent(inout) :: b(:)
        integer(int64),   intent(in)    :: off
        character(len=8), intent(in)    :: tag
        b(off+1:off+8) = transfer(tag, b(1:8))
    end subroutine put_tag

    pure function get_tag( b, off ) result( tag )
        integer(int8),  intent(in) :: b(:)
        integer(int64), intent(in) :: off
        character(len=8) :: tag
        tag = transfer(b(off+1:off+8), tag)
    end function get_tag

    function int2str_8( v ) result( str )
        integer(int64), intent(in) :: v
        character(len=:), allocatable :: str
        character(len=24) :: buf
        write(buf,'(i0)') v
        str = trim(buf)
    end function int2str_8

end module simple_part_exchange
