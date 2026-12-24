!@descr: unit tests for IPC TCP client/helpers/server split modules
module simple_ipc_tcp_socket_tester
use, intrinsic :: iso_c_binding,   only: c_int, c_short, c_char, c_size_t, c_ptr, c_funptr, &
    &c_null_char, c_null_ptr, c_associated, c_f_pointer, c_loc, c_funloc
use simple_posix,                  only: c_pthread_mutex_init, c_pthread_mutex_destroy, c_pthread_mutex_lock, c_pthread_mutex_unlock, &
    c_socket, c_connect, c_send, c_read, c_close, c_usleep, c_bind, c_listen, c_pipe, c_signal, c_kill, SIGHUP, &
    c_pthread_t, c_pthread_create, c_pthread_join, c_run_worker_script
use simple_syslib,                 only: del_file, get_process_id
use simple_string_utils,           only: int2str
use simple_framed_pipe,            only: framed_pipe, FRAME_OK, SEND_OK
use simple_core_module_api,        only: string
use simple_test_utils,             only: assert_true, assert_false, assert_int
use simple_ipc_tcp_socket_helpers, only: TCP_MAX_MSG, POLLIN, POLLOUT, POLLERR, POLLHUP, POLLNVAL, &
    c_pollfd, poll_fds, fd_is_healthy, accept_connection
use simple_ipc_tcp_socket_server,  only: ipc_tcp_socket_server, listener_args, recv_msg, repl_msg, &
    TCP_PORT_MIN, TCP_PORT_MAX
use simple_ipc_tcp_socket_client,  only: ipc_tcp_socket_client, TCP_MAX_RETRIES, TCP_TIMEOUT_MS

implicit none

public :: run_all_ipc_tcp_socket_tests
private

integer, parameter :: TEST_UNREACHABLE_PORT = 65000
integer, parameter :: HELLO_BUF_LEN         = 12
integer, parameter :: NO_LISTENER_BUF_LEN   = 11
integer, parameter :: SLOW_REPLY_US         = 1000 * TCP_TIMEOUT_MS + 200000 ! longer than one read of the client waits
integer, volatile  :: nsignals              = 0

contains

    subroutine run_all_ipc_tcp_socket_tests()
        write(*,'(A)') '**** running all IPC TCP socket tests ****'
        ! helper module coverage
        call test_helpers_constants()
        call test_helpers_poll_fds_bounds_and_zero()
        call test_helpers_fd_is_healthy_invalid_fd()
        call test_helpers_accept_connection_invalid_fd()
        call test_helpers_poll_interrupted_by_signal()
        call test_sockets_close_on_exec()
        ! server module coverage
        call test_server_find_ips_and_port_range()
        call test_server_new_kill_lifecycle()
        call test_server_start_join_lifecycle()
        ! client module and integration coverage
        call test_client_server_roundtrip()
        call test_client_waits_for_a_slow_reply()
        call test_client_send_recv_without_server_fails()
        write(*,'(A)') '**** IPC TCP socket tests done ****'
    end subroutine run_all_ipc_tcp_socket_tests

    subroutine test_helpers_constants()
        write(*,'(A)') 'test_helpers_constants'
        call assert_int(1460, TCP_MAX_MSG, 'TCP_MAX_MSG should be MTU payload (1460)')
        call assert_true(POLLIN   > 0_c_short, 'POLLIN should be positive')
        call assert_true(POLLOUT  > 0_c_short, 'POLLOUT should be positive')
        call assert_true(POLLERR  > 0_c_short, 'POLLERR should be positive')
        call assert_true(POLLHUP  > 0_c_short, 'POLLHUP should be positive')
        call assert_true(POLLNVAL > 0_c_short, 'POLLNVAL should be positive')
    end subroutine test_helpers_constants

    subroutine test_helpers_poll_fds_bounds_and_zero()
        type(c_pollfd) :: fds(2)
        integer        :: nready
        write(*,'(A)') 'test_helpers_poll_fds_bounds_and_zero'
        call poll_fds(fds, -1, 0, nready)
        call assert_int(-1, nready, 'poll_fds should reject n < 0')
        call poll_fds(fds, 3, 0, nready)
        call assert_int(-1, nready, 'poll_fds should reject n > size(fds)')
        call poll_fds(fds, 0, 0, nready)
        call assert_int(0, nready, 'poll_fds should return 0 for n == 0')
    end subroutine test_helpers_poll_fds_bounds_and_zero

    subroutine test_helpers_fd_is_healthy_invalid_fd()
        logical :: ok
        write(*,'(A)') 'test_helpers_fd_is_healthy_invalid_fd'
        ok = fd_is_healthy(-1_c_int)
        call assert_false(ok, 'fd_is_healthy should be false for invalid fd')
    end subroutine test_helpers_fd_is_healthy_invalid_fd

    subroutine test_helpers_accept_connection_invalid_fd()
        integer(c_int) :: conn_fd
        write(*,'(A)') 'test_helpers_accept_connection_invalid_fd'
        conn_fd = accept_connection(-1_c_int)
        call assert_true(conn_fd < 0_c_int, 'accept_connection should fail for invalid listener fd')
    end subroutine test_helpers_accept_connection_invalid_fd

    ! a signal during the wait is not an error: nothing is ready, and the caller polls again
    subroutine test_helpers_poll_interrupted_by_signal()
        type(c_pollfd)    :: fds(1)
        type(c_pthread_t) :: thread
        type(c_funptr)    :: previous, ignored
        type(c_ptr)       :: retval
        integer(c_int)    :: pipe_fds(2), rc
        integer           :: nready
        write(*,'(A)') 'test_helpers_poll_interrupted_by_signal'
        rc = c_pipe(pipe_fds)
        call assert_int(0, int(rc), 'a pipe that stays empty opens')
        fds(1)%fd = pipe_fds(1)
        nsignals  = 0
        previous  = c_signal(SIGHUP, c_funloc(count_signal))
        rc = c_pthread_create(thread, c_funloc(send_signal), c_null_ptr)
        call assert_int(0, int(rc), 'the thread that sends the signal starts')
        call poll_fds(fds, 1, 300, nready)
        rc = c_pthread_join(thread, retval)
        ignored = c_signal(SIGHUP, previous)
        call assert_int(1, nsignals, 'the signal arrived')
        call assert_int(0, nready, 'an interrupted wait reports nothing ready, not an error')
        rc = c_close(pipe_fds(1))
        rc = c_close(pipe_fds(2))
    end subroutine test_helpers_poll_interrupted_by_signal

    subroutine send_signal( arg ) bind(c)
        type(c_ptr), value :: arg
        integer(c_int) :: rc
        rc = c_usleep(50000)
        rc = c_kill(get_process_id(), SIGHUP)
    end subroutine send_signal

    subroutine count_signal( sig ) bind(c)
        integer(c_int), value :: sig
        nsignals = nsignals + 1
    end subroutine count_signal

    ! a program this process starts has none of its sockets: listening, connecting or accepted
    subroutine test_sockets_close_on_exec()
        character(len=:), allocatable :: script
        integer(c_int) :: fds(3), rc
        integer        :: i, port, unit
        write(*,'(A)') 'test_sockets_close_on_exec'
        fds(1) = c_socket()
        do port = TCP_PORT_MIN, TCP_PORT_MAX
            rc = c_bind(fds(1), port)
            if( rc == 0 ) exit
        enddo
        rc = c_listen(fds(1), 1_c_int)
        call assert_int(0, int(rc), 'a socket listens')
        fds(2) = c_socket()
        rc = c_connect(fds(2), '127.0.0.1'//c_null_char, port, TCP_TIMEOUT_MS)
        call assert_int(0, int(rc), 'another connects to it')
        if( rc == 0 )then
            fds(3) = accept_connection(fds(1))
            call assert_true(fds(3) >= 0, 'and is accepted')
            script = 'inherited sockets '//int2str(get_process_id())//'.sh'
            open(newunit=unit, file=script, status='new', action='write')
            do i = 1, 3
                write(unit,'(A)') 'if ( : >&'//int2str(int(fds(i)))//' ) 2>/dev/null; then exit '//int2str(i)//'; fi'
            enddo
            close(unit)
            call assert_int(0, int(c_run_worker_script(script//c_null_char)),&
                &'no socket is open in a script (1: the listening, 2: the connected, 3: the accepted one)')
            call del_file(script)
            rc = c_close(fds(3))
        endif
        rc = c_close(fds(2))
        rc = c_close(fds(1))
    end subroutine test_sockets_close_on_exec

    subroutine test_server_find_ips_and_port_range()
        type(ipc_tcp_socket_server) :: server
        type(string)                :: ips
        write(*,'(A)') 'test_server_find_ips_and_port_range'
        call server%find_server_ips()
        ips = server%get_server_ips()
        if( ips%is_allocated() ) then
            call assert_false(index(ips%to_char(), '127.') > 0, 'find_server_ips should skip loopback 127.* entries')
        else
            call assert_true(.true., 'find_server_ips may be empty in minimal/container environments')
        end if
        call assert_int(-1, server%get_port(), 'new server object should have port=-1 before start')
        call assert_true(TCP_PORT_MIN < TCP_PORT_MAX, 'server port range constants should be valid')
    end subroutine test_server_find_ips_and_port_range

    subroutine test_server_new_kill_lifecycle()
        type(listener_args), target :: largs
        type(ipc_tcp_socket_server) :: server
        write(*,'(A)') 'test_server_new_kill_lifecycle'
        call init_listener_args(largs)
        call server%new(c_funloc(listener_ready_once), c_loc(largs))
        call assert_true(server%is_listening(), 'server should report listening after new()')
        call assert_port_in_range(server%get_port(), 'server bound port should be inside configured range')
        call server%kill()
        call assert_false(server%is_listening(), 'server should not report listening after kill()')
        call assert_int(-1, server%get_port(), 'server port should reset to -1 after kill()')
        call destroy_listener_args(largs)
    end subroutine test_server_new_kill_lifecycle

    subroutine test_server_start_join_lifecycle()
        type(listener_args), target :: largs
        type(ipc_tcp_socket_server) :: server
        integer                     :: port
        write(*,'(A)') 'test_server_start_join_lifecycle'
        call init_listener_args(largs)
        call server%start_listener(c_funloc(listener_ready_once), c_loc(largs))
        call assert_true(server%is_listening(), 'server should report listening after start_listener()')
        port = server%get_port()
        call assert_port_in_range(port, 'start_listener() should bind inside configured port range')
        call poke_server_port(port)
        call server%join_listener()
        call assert_false(server%is_listening(), 'server should not report listening after join_listener()')
        call assert_int(-1, server%get_port(), 'server port should reset to -1 after join_listener()')
        call destroy_listener_args(largs)
    end subroutine test_server_start_join_lifecycle

    subroutine test_client_server_roundtrip()
        type(listener_args),           target              :: largs
        character(kind=c_char),        target              :: rcv_buffer(TCP_MAX_MSG)
        character(kind=c_char, len=:), allocatable, target :: snd_buffer
        type(ipc_tcp_socket_server) :: server
        type(ipc_tcp_socket_client) :: client
        integer                     :: nread
        logical                     :: sent
        write(*,'(A)') 'test_client_server_roundtrip'
        call init_listener_args(largs)
        call server%new(c_funloc(listener_ok_once), c_loc(largs))
        call assert_true(server%is_listening(), 'server should be listening before client roundtrip')
        call client%new(string('127.0.0.1'), server%get_port())
        allocate(character(kind=c_char, len=HELLO_BUF_LEN) :: snd_buffer)
        snd_buffer = 'hello-server'
        call client%send_recv_msg(snd_buffer, rcv_buffer, sent, nread)
        call assert_true(sent, 'client send_recv_msg should succeed against local echo listener')
        call assert_int(2, nread, 'client send_recv_msg should read the reply, without its frame header')
        call assert_true(all(rcv_buffer(1:2) == ['O', 'K']), 'and hand it over as sent')
        call client%kill()
        call server%kill()
        call destroy_listener_args(largs)
    end subroutine test_client_server_roundtrip

    ! the listener serves one connection and answers late: a client that gave up on it would get no reply at all
    subroutine test_client_waits_for_a_slow_reply()
        type(listener_args),           target      :: largs
        integer(c_int),                target      :: delay_us
        character(kind=c_char),        target      :: rcv_buffer(TCP_MAX_MSG)
        character(kind=c_char, len=:), allocatable :: snd_buffer
        type(ipc_tcp_socket_server) :: server
        type(ipc_tcp_socket_client) :: client
        integer                     :: nread
        logical                     :: sent
        write(*,'(A)') 'test_client_waits_for_a_slow_reply'
        call init_listener_args(largs)
        delay_us       = SLOW_REPLY_US
        largs%data_ptr = c_loc(delay_us)
        call server%new(c_funloc(listener_ok_once), c_loc(largs))
        call client%new(string('127.0.0.1'), server%get_port())
        call client%set_retry_backoff_ms(0)
        snd_buffer = 'hello-server'
        call client%send_recv_msg(snd_buffer, rcv_buffer, sent, nread)
        call assert_true(sent, 'a reply slower than one read is waited for on the same connection')
        call client%kill()
        call server%kill()
        call destroy_listener_args(largs)
    end subroutine test_client_waits_for_a_slow_reply

    subroutine test_client_send_recv_without_server_fails()
        character(kind=c_char),        target              :: rcv_buffer(TCP_MAX_MSG)
        character(kind=c_char, len=:), allocatable, target :: snd_buffer
        type(ipc_tcp_socket_client) :: client
        integer                     :: nread
        logical                     :: sent
        write(*,'(A)') 'test_client_send_recv_without_server_fails'
        call assert_true(TCP_MAX_RETRIES > 0, 'client retry constant should be positive')
        call assert_true(TCP_TIMEOUT_MS  > 0, 'client timeout constant should be positive')
        call client%new(string('127.0.0.1'), TEST_UNREACHABLE_PORT)
        call client%set_retry_backoff_ms(0) ! the five retries are the contract, the second-long pauses are not
        allocate(character(kind=c_char, len=NO_LISTENER_BUF_LEN) :: snd_buffer)
        snd_buffer = 'no-listener'
        call client%send_recv_msg(snd_buffer, rcv_buffer, sent, nread)
        call assert_false(sent, 'client send_recv_msg should fail when no listener is running')
        call assert_int(0, nread, 'nread should remain 0 when send_recv_msg fails')
        call client%kill()
    end subroutine test_client_send_recv_without_server_fails

    subroutine init_listener_args(largs)
        type(listener_args), intent(inout) :: largs
        integer(c_int) :: rc
        write(*,'(A)') 'init_listener_args'
        largs%fd       = -1_c_int
        largs%ready    = 0_c_int
        largs%data_ptr = c_null_ptr
        rc = c_pthread_mutex_init(largs%mutex)
        call assert_int(0, int(rc), 'listener mutex init should succeed')
    end subroutine init_listener_args

    subroutine destroy_listener_args(largs)
        type(listener_args), intent(inout) :: largs
        integer(c_int) :: rc
        write(*,'(A)') 'destroy_listener_args'
        rc = c_pthread_mutex_destroy(largs%mutex)
        call assert_int(0, int(rc), 'listener mutex destroy should succeed')
        call assert_true(c_pthread_mutex_lock(largs%mutex) /= 0, 'locking an empty mutex returns an error')
        call assert_true(c_pthread_mutex_unlock(largs%mutex) /= 0, 'unlocking an empty mutex returns an error')
    end subroutine destroy_listener_args

    subroutine assert_port_in_range(port, msg)
        integer,          intent(in) :: port
        character(len=*), intent(in) :: msg
        write(*,'(A)') 'assert_port_in_range'
        call assert_true(port >= TCP_PORT_MIN .and. port <= TCP_PORT_MAX, msg)
    end subroutine assert_port_in_range

    subroutine poke_server_port(port)
        integer, intent(in) :: port
        integer(c_int), target :: ping
        integer(c_int) :: fd
        integer(c_int) :: rc, attempt
        write(*,'(A)') 'poke_server_port'
        fd = c_socket()
        call assert_true(fd >= 0_c_int, 'poke helper should open socket')
        if( fd < 0_c_int ) return
        rc = c_connect(fd, '127.0.0.1'//c_null_char, port, TCP_TIMEOUT_MS)
        call assert_int(0, int(rc), 'poke helper should connect to listener')
        if( rc == 0_c_int ) then
            ping = 1_c_int
            rc   = int(c_send(fd, c_loc(ping), int(storage_size(ping)/8, c_size_t)), c_int)
            call assert_true(rc >= 0_c_int, 'poke helper should send one wake payload')
            rc = int(c_read(fd, c_loc(ping), 1_c_size_t))
            call assert_int(0, rc, 'the one-shot listener closed its end')
            ! A first write after FIN can succeed before the reset reaches the sender.
            do attempt = 1, 20
                rc = int(c_send(fd, c_loc(ping), 1_c_size_t))
                if( rc < 0 ) exit
                rc = c_usleep(1000)
            enddo
            call assert_true(rc < 0, 'sending to the closed peer fails without SIGPIPE')
            ! If the first error was ECONNRESET, the next send must also survive EPIPE.
            rc = int(c_send(fd, c_loc(ping), 1_c_size_t))
            call assert_true(rc < 0, 'sending again after reset returns an error')
        end if
        rc = c_close(fd)
        call assert_int(0, int(rc), 'poke helper should close socket')
    end subroutine poke_server_port

    subroutine listener_ready_once(arg_ptr) bind(c)
        type(c_ptr),                             value   :: arg_ptr
        type(listener_args),                     pointer :: args
        character(kind=c_char, len=TCP_MAX_MSG), target  :: msg
        integer(c_int) :: conn_fd
        integer        :: nread
        logical        :: ok
        integer(c_int) :: rc
        write(*,'(A)') 'listener_ready_once'
        if( .not. c_associated(arg_ptr) ) return
        call c_f_pointer(arg_ptr, args)
        rc = c_pthread_mutex_lock(args%mutex)
        args%ready = 1_c_int
        rc = c_pthread_mutex_unlock(args%mutex)
        msg     = ''
        conn_fd = -1_c_int
        call recv_msg(args%fd, conn_fd, msg, nread, ok)
    end subroutine listener_ready_once

    ! Receives one framed message and answers OK, after the delay data_ptr points at when there is one.
    subroutine listener_ok_once(arg_ptr) bind(c)
        type(c_ptr),         value       :: arg_ptr
        type(listener_args), pointer     :: args
        integer(c_int),      pointer     :: delay_us
        character(len=:),    allocatable :: msg
        type(framed_pipe) :: chan
        integer(c_int)    :: conn_fd, rc
        integer           :: status
        write(*,'(A)') 'listener_ok_once'
        if( .not. c_associated(arg_ptr) ) return
        call c_f_pointer(arg_ptr, args)
        rc = c_pthread_mutex_lock(args%mutex)
        args%ready = 1_c_int
        rc = c_pthread_mutex_unlock(args%mutex)
        conn_fd = accept_connection(args%fd)
        if( conn_fd < 0 ) return
        call chan%new(int(conn_fd), int(conn_fd), TCP_MAX_MSG, no_sigpipe=.true.)
        status = chan%receive_frame(msg)
        if( c_associated(args%data_ptr) )then
            call c_f_pointer(args%data_ptr, delay_us)
            rc = c_usleep(delay_us)
        endif
        if( status == FRAME_OK ) status = chan%send_frame('OK')
        rc = c_close(conn_fd)
    end subroutine listener_ok_once

end module simple_ipc_tcp_socket_tester
