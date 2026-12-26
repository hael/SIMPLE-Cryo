!@descr: one mapping of memory and, when it is shared, its descriptor: made, passed through a socket, adopted, released
! A shared object is sized once when it is made (memfd_create on Linux, an exclusive POSIX object unlinked at once
! elsewhere) and mapped for reading and writing; a private mapping is anonymous memory. A descriptor travels with
! its key and size through a Unix datagram socket; the receiver maps it and closes it, so that its mapping alone
! holds the object. kill unmaps and closes, and nothing else gives the memory back.
module simple_shared_memory
use, intrinsic :: iso_c_binding,   only: c_ptr, c_null_ptr, c_associated, c_f_pointer, c_loc, c_int, c_int64_t
use, intrinsic :: iso_fortran_env, only: int8, int64
use simple_posix,                  only: c_close
use simple_syslib,                 only: shm_create, shm_map, shm_unmap, shmem_resident_bytes, fd_size, send_fd, recv_fd
implicit none

public :: shared_memory
private

! errnos on Linux and macOS: no descriptor to send, a descriptor smaller than announced
integer, parameter :: EBADF = 9, EINVAL = 22

type :: shared_memory
    private
    integer(int8), pointer :: mem(:)   => null() ! the mapping as bytes
    type(c_ptr)            :: base     = c_null_ptr
    integer(int64)         :: nbytes   = 0_int64
    integer                :: fd       = -1      ! the descriptor this process keeps, -1 for none
    integer                :: err      = 0       ! the errno of the last failure, 0 for none
    logical                :: l_shared = .false. ! the mapping is of a shared object
  contains
    procedure :: new
    procedure :: new_private
    procedure :: send
    procedure :: receive
    procedure :: ptr
    procedure :: view
    procedure :: bytes
    procedure :: resident_bytes
    procedure :: is_shared
    procedure :: get_errno
    procedure :: kill
    procedure, private :: map
    procedure, private :: kill_keep_errno
end type shared_memory

contains

    ! a shared object of nbytes, mapped; ok is .false. (the errno in get_errno) when it cannot be made or mapped
    subroutine new( self, nbytes, ok )
        class(shared_memory), intent(inout) :: self
        integer(int64),       intent(in)    :: nbytes
        logical,              intent(out)   :: ok
        integer(c_int) :: fd
        call self%kill()
        ok = .false.
        fd = shm_create(int(nbytes, c_int64_t))
        if( fd < 0 )then
            self%err = -int(fd)
            return
        endif
        self%fd = int(fd)
        call self%map(nbytes, ok)
        self%l_shared = ok
        if( .not. ok ) call self%kill_keep_errno()
    end subroutine new

    ! nbytes of private anonymous memory; ok as for new
    subroutine new_private( self, nbytes, ok )
        class(shared_memory), intent(inout) :: self
        integer(int64),       intent(in)    :: nbytes
        logical,              intent(out)   :: ok
        call self%kill()
        call self%map(nbytes, ok)
    end subroutine new_private

    ! passes this shared object's descriptor through the socket sock with its key and size, without waiting
    logical function send( self, sock, key1, key2 ) result( ok )
        class(shared_memory), intent(inout) :: self
        integer,              intent(in)    :: sock
        integer(int64),       intent(in)    :: key1, key2
        integer(c_int) :: rc
        ok = .false.
        if( self%fd < 0 )then
            self%err = EBADF
            return
        endif
        rc = send_fd(int(sock, c_int), int(self%fd, c_int), int(key1, c_int64_t), int(key2, c_int64_t),&
            &int(self%nbytes, c_int64_t))
        self%err = -int(rc)
        ok = rc == 0
    end function send

    ! the shared object of (key1, key2) from the socket sock within timeout_ms, mapped at the size it was announced
    ! with (the object may be larger: macOS rounds it to pages) and its descriptor closed. ok is .false. on
    ! time-out, an object smaller than announced or a failed mapping
    subroutine receive( self, sock, key1, key2, timeout_ms, ok )
        class(shared_memory), intent(inout) :: self
        integer,              intent(in)    :: sock, timeout_ms
        integer(int64),       intent(in)    :: key1, key2
        logical,              intent(out)   :: ok
        integer(c_int64_t) :: announced
        integer(c_int)     :: fd, rc
        call self%kill()
        ok = .false.
        fd = recv_fd(int(sock, c_int), int(key1, c_int64_t), int(key2, c_int64_t), int(timeout_ms, c_int), announced)
        if( fd < 0 )then
            self%err = -int(fd)
            return
        endif
        if( announced < 1_c_int64_t )then
            rc = c_close(fd)
            self%err = EINVAL
            return
        endif
        if( fd_size(fd) < announced )then
            rc = c_close(fd)
            self%err = EINVAL
            return
        endif
        self%fd = int(fd)
        call self%map(int(announced, int64), ok)
        rc = c_close(int(self%fd, c_int))
        self%fd = -1
        self%l_shared = ok
        if( .not. ok ) call self%kill_keep_errno()
    end subroutine receive

    ! the address offset bytes into the mapping (0 <= offset < bytes())
    function ptr( self, offset ) result( p )
        class(shared_memory), intent(in) :: self
        integer(int64),       intent(in) :: offset
        type(c_ptr) :: p
        p = c_null_ptr
        if( .not. associated(self%mem) ) return
        if( offset < 0_int64 .or. offset >= self%nbytes ) return
        p = c_loc(self%mem(offset + 1_int64))
    end function ptr

    ! the mapping as bytes: n of them from offset (empty when they do not lie inside it)
    function view( self, offset, n ) result( b )
        class(shared_memory), intent(in) :: self
        integer(int64),       intent(in) :: offset, n
        integer(int8), pointer :: b(:)
        b => null()
        if( .not. associated(self%mem) ) return
        if( offset < 0_int64 .or. n < 0_int64 .or. offset > self%nbytes - n ) return
        b => self%mem(offset + 1_int64:offset + n)
    end function view

    pure integer(int64) function bytes( self )
        class(shared_memory), intent(in) :: self
        bytes = self%nbytes
    end function bytes

    ! what of a shared object counts in this process's footprint (bytes), 0 for a private mapping
    integer(int64) function resident_bytes( self )
        class(shared_memory), intent(in) :: self
        resident_bytes = 0_int64
        if( self%l_shared ) resident_bytes = int(shmem_resident_bytes(self%base, int(self%nbytes, c_int64_t)), int64)
    end function resident_bytes

    pure logical function is_shared( self )
        class(shared_memory), intent(in) :: self
        is_shared = self%l_shared
    end function is_shared

    ! the errno of the last failure, 0 for none
    pure integer function get_errno( self )
        class(shared_memory), intent(in) :: self
        get_errno = self%err
    end function get_errno

    ! unmapped and the descriptor closed; harmless when repeated
    subroutine kill( self )
        class(shared_memory), intent(inout) :: self
        call self%kill_keep_errno()
        self%err = 0
    end subroutine kill

    ! ---- private ----

    subroutine map( self, nbytes, ok )
        class(shared_memory), intent(inout) :: self
        integer(int64),       intent(in)    :: nbytes
        logical,              intent(out)   :: ok
        integer(c_int) :: err
        ok = .false.
        self%base = shm_map(int(self%fd, c_int), int(nbytes, c_int64_t), err)
        if( .not. c_associated(self%base) )then
            self%err = int(err)
            return
        endif
        self%nbytes = nbytes
        call c_f_pointer(self%base, self%mem, [nbytes])
        ok = .true.
    end subroutine map

    subroutine kill_keep_errno( self )
        class(shared_memory), intent(inout) :: self
        integer(c_int) :: rc
        if( c_associated(self%base) ) rc = shm_unmap(self%base, int(self%nbytes, c_int64_t))
        if( self%fd >= 0 ) rc = c_close(int(self%fd, c_int))
        self%mem      => null()
        self%base     = c_null_ptr
        self%nbytes   = 0_int64
        self%fd       = -1
        self%l_shared = .false.
    end subroutine kill_keep_errno

end module simple_shared_memory
