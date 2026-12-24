!@descr: TCP client that sends a request and reads the reply from the first reachable server of a list
! connect() reuses a healthy socket, else tries each comma-separated IP with SO_KEEPALIVE and
! TCP_TIMEOUT_MS connect/send/receive timeouts. A request and its reply each travel as one frame (framed_pipe).
! send_recv_msg waits up to TCP_REPLY_TIMEOUT_MS for a slow server and sends the request again, on a new connection,
! up to TCP_MAX_RETRIES times: a server may see a request twice, so one that must act once carries an id.
module simple_ipc_tcp_socket_client
use, intrinsic :: iso_c_binding,   only: c_int, c_char, c_null_char
use, intrinsic :: iso_fortran_env, only: int64
use simple_posix,                  only: c_socket, c_connect, c_close, c_usleep
use simple_syslib,                 only: monotonic_ns
use simple_core_module_api,        only: logfhandle, string
use simple_framed_pipe,            only: framed_pipe, FRAME_OK, FRAME_NONE, SEND_OK
use simple_ipc_tcp_socket_helpers, only: c_pollfd, fd_is_healthy, TCP_MAX_MSG

implicit none

integer, parameter :: TCP_MAX_RETRIES      = 5
integer, parameter :: TCP_TIMEOUT_MS       = 1000    ! 1 second timeout for connect/send/recv operations
integer, parameter :: TCP_REPLY_TIMEOUT_MS = 10000   ! longest wait for the reply to a request that was sent
logical, parameter :: DEBUG                = .false. ! Debug flag

public :: ipc_tcp_socket_client
public :: TCP_MAX_RETRIES, TCP_TIMEOUT_MS
public :: c_pollfd

private
#include "simple_local_flags.inc"

type :: ipc_tcp_socket_client
    private
    integer             :: port = -1
    integer(kind=c_int) :: fd   = -1
    type(string)        :: server_ips
    type(string)        :: server_ip
    type(framed_pipe)   :: chan                              ! the frames of the open connection
    integer             :: retry_backoff_ms = TCP_TIMEOUT_MS ! pause between send_recv_msg retries
  contains
    procedure :: new
    procedure :: connect
    procedure :: kill
    procedure :: send_recv_msg
    procedure :: set_retry_backoff_ms
    procedure, private :: disconnect
end type ipc_tcp_socket_client

contains

    ! Reset state and set the target server list and port.
    subroutine new(self, server_list, port)
        class(ipc_tcp_socket_client), intent(inout) :: self
        type(string),                 intent(in)    :: server_list
        integer,                      intent(in)    :: port
        call self%kill() ! close any existing connection and reset state
        self%port       = port
        self%server_ips = server_list
    end subroutine new

    ! Pause between the retries of send_recv_msg (default TCP_TIMEOUT_MS); 0 retries at once.
    ! Tests of the failure path set it to 0 so that five retries do not cost four seconds.
    subroutine set_retry_backoff_ms(self, backoff_ms)
        class(ipc_tcp_socket_client), intent(inout) :: self
        integer,                      intent(in)    :: backoff_ms
        self%retry_backoff_ms = max(0, backoff_ms)
    end subroutine set_retry_backoff_ms

    ! Close an open socket (if any) and reset object fields.
    subroutine kill(self)
        class(ipc_tcp_socket_client), intent(inout) :: self
        call self%disconnect()
        self%port       = -1
        self%server_ip  = string('')
        self%server_ips = string('')
    end subroutine kill

    ! Close the connection, if there is one, and forget what was buffered from it.
    subroutine disconnect(self)
        class(ipc_tcp_socket_client), intent(inout) :: self
        integer(kind=c_int) :: rc
        if( self%fd >= 0 ) then
            rc = c_close(self%fd)
            if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> IPC_TCP_SOCKET_CLIENT: c_close failed, rc=', rc
        end if
        self%fd = -1
        call self%chan%kill()
    end subroutine disconnect

    ! Try each IP in self%server_ips on self%port until one connects.
    ! Reuses self%fd if it is still healthy.  SO_KEEPALIVE keeps dead connections from hanging send/recv calls indefinitely, but
    ! per-socket send/receive timeouts are always set on new connections.
    ! self%fd remains -1 if every IP is unreachable.
    subroutine connect( self )
        class(ipc_tcp_socket_client), intent(inout) :: self
        integer(kind=c_int) :: fd, rc
        character(len=:), allocatable :: iplist
        character(len=64) :: token
        integer           :: i, tok_start, iplen, tok_len, tlen
        if( self%port < 0 )                        return
        if( .not. self%server_ips%is_allocated() ) return
        ! reuse the existing connection if it is still open and healthy
        if( self%fd >= 0 ) then
            if( fd_is_healthy(self%fd) ) then
                if( DEBUG ) write(logfhandle,'(A,A,A,I0)') '>>> IPC_TCP_SOCKET_CLIENT: reusing healthy existing connection to server: ', &
                    self%server_ip%to_char(), ' on port ', self%port
                return
            end if
            if( DEBUG ) write(logfhandle,'(A)') '>>> IPC_TCP_SOCKET_CLIENT: existing connection is not healthy, closing and retrying'
            call self%disconnect()
        end if
        self%server_ip = string('')
        iplist    = trim(self%server_ips%to_char()) // ","
        iplen     = len_trim(iplist)
        tok_start = 1
        do i = 1, iplen
            if( iplist(i:i) == ',' ) then
                tok_len = i - tok_start
                if( tok_len > 0 ) then
                    token = adjustl(iplist(tok_start : tok_start + tok_len - 1))
                    tlen  = len_trim(token)
                    if( tlen > 0 .and. tlen <= 64 ) then
                        fd = c_socket()
                        if( fd >= 0 ) then
                            rc = c_connect(fd, token(1:tlen)//c_null_char, self%port, TCP_TIMEOUT_MS)
                            if( rc == 0 ) then
                                self%fd = fd
                                call self%chan%new(int(fd), int(fd), TCP_MAX_MSG, no_sigpipe=.true.)
                                call self%chan%limit_partial_frames(TCP_MAX_RETRIES)
                                self%server_ip = string(token(1:tlen))
                                ! A TCP handshake alone does not prove the address can carry frames. Keep
                                ! this socket while healthy, but start the next connection at the next IP.
                                if( i < iplen ) self%server_ips = string(iplist(i+1:iplen)//iplist(:i-1))
                                if( DEBUG ) write(logfhandle,'(A,A,A,I0)')'>>> IPC_TCP_SOCKET connected to server: ', &
                                    self%server_ip%to_char(), ' on port ', self%port
                                return
                            end if
                            rc = c_close(fd)
                            if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> IPC_TCP_SOCKET_CLIENT: c_close failed after failed connect, rc=', rc
                        end if
                    end if
                end if
                tok_start = i + 1
            end if
        end do
        write(logfhandle,'(A,I0)') '>>> IPC_TCP_SOCKET_CLIENT: failed to connect to any server IP on port ', self%port
    end subroutine connect

    ! Sends the request and waits for its reply, which holds at least one byte. A slow server is waited for on the
    ! same connection; an error, an end of file or no reply in time discards the connection and sends again on a new one.
    subroutine send_recv_msg( self, snd_buffer, rcv_buffer, sent, nread )
        class(ipc_tcp_socket_client),  intent(inout) :: self
        character(kind=c_char),        intent(inout) :: rcv_buffer(TCP_MAX_MSG)
        character(len=:), allocatable, intent(in)    :: snd_buffer
        logical,                       intent(out)   :: sent
        integer,                       intent(out)   :: nread
        character(len=:), allocatable :: reply
        integer(kind=c_int) :: rc
        integer(int64)      :: t_end
        integer             :: itry, status
        sent  = .false.
        nread = 0
        do itry = 1, TCP_MAX_RETRIES
            call self%connect() ! ensure we have a connection before trying to send
            if( self%fd >= 0 ) then
                if( self%chan%send_frame(snd_buffer) == SEND_OK ) then
                    t_end = monotonic_ns() + int(TCP_REPLY_TIMEOUT_MS, int64) * 1000000_int64
                    do
                        status = self%chan%receive_frame(reply) ! one read waits TCP_TIMEOUT_MS at most
                        if( status /= FRAME_NONE .or. monotonic_ns() >= t_end ) exit
                    end do
                    if( status == FRAME_OK ) then
                        nread             = len(reply)
                        rcv_buffer(:nread) = transfer(reply, rcv_buffer(:nread))
                        sent              = .true.
                        return
                    end if
                end if
                write(logfhandle,'(A,A,A,I0)') '>>> IPC_TCP_SOCKET_CLIENT: request failed at ', self%server_ip%to_char(), &
                    &':', self%port
                call self%disconnect() ! a late reply must not answer the next request
            end if
            if( itry < TCP_MAX_RETRIES .and. self%retry_backoff_ms > 0 )then
                rc = c_usleep(self%retry_backoff_ms * 1000_c_int)
            endif
        end do
        write(logfhandle,'(A)') '>>> IPC_TCP_SOCKET_CLIENT: send_recv_msg failed after retries'
    end subroutine send_recv_msg

end module simple_ipc_tcp_socket_client
