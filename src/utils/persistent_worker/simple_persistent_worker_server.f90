!@descr: TCP poll-loop server that hands tasks to persistent SIMPLE worker processes in reply to their heartbeats
! Per heartbeat the listener replies with a task, STATUS idle, or TERMINATE (shutdown, bad id/UID, scale-down).
! queue_task() submits WORKER_NEW_TASK_MSG over a self-connection; dispatched tasks keep that msg_type.
! Invariants: server owns the mutex; queues/job_count are listener-local; no socket I/O under the
! mutex; port is zeroed only after the join.
module simple_persistent_worker_server
use simple_core_module_api
use simple_string,                              only: string
use simple_persistent_worker_message_types,     only: WORKER_STATUS_MSG, WORKER_TERMINATE_MSG, WORKER_HEARTBEAT_MSG, WORKER_NEW_TASK_MSG
use simple_persistent_worker_message_task,      only: qsys_persistent_worker_message_task
use simple_persistent_worker_message_status,    only: qsys_persistent_worker_message_status
use simple_persistent_worker_message_heartbeat, only: qsys_persistent_worker_message_heartbeat
use simple_persistent_worker_message_terminate, only: qsys_persistent_worker_message_terminate
use simple_ipc_tcp_socket_server,               only: ipc_tcp_socket_server, listener_args, c_pollfd, poll_fds
use simple_ipc_tcp_socket_client,               only: ipc_tcp_socket_client
use simple_posix,                               only: c_pthread_mutex_lock, c_pthread_mutex_unlock,  &
    c_pthread_mutex_init, c_pthread_mutex_destroy, &
    c_usleep, c_accept, c_close, c_getpid
use simple_syslib,                              only: fd_set_nonblock, monotonic_ns
use simple_framed_pipe,                         only: framed_pipe, FRAME_OK, FRAME_NONE, FRAME_EOF, FRAME_BAD_LENGTH, SEND_OK
use simple_ipc_tcp_socket_helpers,              only: fd_is_healthy, POLLIN
use iso_c_binding,                              only: c_ptr, c_int, c_char, c_short, c_associated, c_f_pointer, c_loc, c_funloc
use iso_fortran_env,                            only: int64
implicit none

public :: persistent_worker
public :: forget_inherited_persistent_worker
public :: persistent_worker_server
public :: TCP_BUFSZ
private
#include "simple_local_flags.inc"

! Named constants for status reply codes sent to workers
integer, parameter :: WORKER_STATUS_IDLE    = 0                   ! server has no pending task
integer, parameter :: WORKER_STATUS_ERROR   = 2                   ! message was malformed or invalid
integer, parameter :: TASK_QUEUE_SIZE       = 1000                ! max tasks per priority level; arbitrary large value
integer, parameter :: N_REMEMBERED_TASKS    = 2 * TASK_QUEUE_SIZE ! accepted submissions kept to recognise a repeated one
integer, parameter :: MSG_TYPE_BYTES        = storage_size(0) / 8 ! every message starts with its type
integer, parameter :: TCP_BUFSZ             = 1460    ! TCP MTU (1500) - IP header (20) - TCP header (20)
integer, parameter :: KILL_WAIT_TIME_US     = 2000000 ! longest wait in kill() for the workers to receive TERMINATE (us)
integer, parameter :: KILL_POLL_TIME_US     = 10000   ! how often kill() checks whether every worker has been told (us)
integer, parameter :: POLL_TIMEOUT_MS       = 100     ! timeout for poll() in milliseconds
integer, parameter :: MAX_PARTIAL_RETRIES   = 100     ! full-socket retries (10 ms apart) before a begun reply is abandoned
integer, parameter :: SWEEP_PERIOD          = 1       ! sweep dead fds every N poll wakeups (1 = every wakeup)
integer, parameter :: SCALE_DOWN_COOLDOWN_S = 300     ! queue-pressure cooldown before idle worker scale-down (seconds)
integer, parameter :: SCALE_UP_COOLDOWN_S   = 15      ! queue-pressure cooldown before requesting worker warm-up (seconds)
logical, parameter :: DEBUG                 = .false. ! set to .true. to enable verbose debug logging in the listener thread

! Module-level singleton tracking the persistent worker pool.
! Only accessed from the main (non-listener) thread; no mutex needed.
type persistent_worker_runtime
    integer                                 :: n_workers       = 0 ! number of worker slots launched
    integer                                 :: nthr_per_worker = 0 ! thread count per worker process; for a client of
    ! another process's server, that server's (0: not given)
    type(string)                            :: launch_backend      ! base scheduler used to launch workers
    type(persistent_worker_server), pointer :: server => null()    ! owning server object
end type persistent_worker_runtime

type(persistent_worker_runtime) :: persistent_worker

! Shared state accessed by both the caller thread (new, kill, getters, setters)
! and the listener pthread — always under mutex protection.
type persistent_worker_data
    integer                 :: n_workers                                  = 0       ! number of worker slots (valid worker_id 1..n_workers)
    integer                 :: n_active_workers                           = 0       ! count of workers with a live identity; refreshed on every heartbeat
    integer                 :: nthr_per_worker                            = 1       ! configured thread capacity per worker process
    integer                 :: queue_pressure_workers_required            = 0       ! estimated workers needed for queued backlog + currently running tasks
    integer(timer_int_kind) :: queue_pressure_below_since                 = 0       ! first heartbeat_time where pressure stayed below active workers
    integer(timer_int_kind) :: queue_pressure_above_since                 = 0       ! first heartbeat_time where pressure exceeded active workers
    integer                 :: n_warmup_worker_ids                        = 0       ! number of worker slots requested for warm-up relaunch
    integer                 :: warmup_worker_ids(TASK_QUEUE_SIZE)         = 0       ! 1-based worker slot ids requested for warm-up relaunch
    logical                 :: launch_pending_worker_ids(TASK_QUEUE_SIZE) = .false. ! .true. when a warm-up launch has been submitted for slot and worker has not connected yet
    logical                 :: enable_warmup_cooldown                     = .false. ! .true. enables queue-pressure warmup/cooldown autoscaling
    logical                 :: l_terminate                                = .false. ! set .true. by kill(); listener sends TERMINATE to all workers
    integer                 :: n_terminate_sent                           = 0       ! TERMINATE replies sent since l_terminate was set; kill() waits on it
end type persistent_worker_data

! TCP accept-loop server that receives worker heartbeats and dispatches
! tasks to workers.  Owns the mutex in listener_args; start with new(),
! stop with kill().
type persistent_worker_server
    integer                                   :: port         = 0        ! TCP listen port; 0 when not running
    integer                                   :: n_workers    = 0
    integer                                   :: nthr_workers = 0        ! total worker thread slots to support
    integer                                   :: job_count    = 0        ! unused; job_ids come from the listener-local job_count
    type(string)                              :: host_ips                ! comma-separated local IP addresses
    type(string),                 allocatable :: startup_status(:)       ! initial worker exit files, checked by the owning process
    type(ipc_tcp_socket_server)               :: ipc_socket_server       ! underlying TCP socket and listener thread
    type(ipc_tcp_socket_client)               :: ipc_socket_client
    type(listener_args),          pointer     :: listener_args => null() ! C-struct forwarded to the listener pthread
    type(persistent_worker_data), pointer     :: worker_data   => null() ! shared state (workers + queues); mutex-protected
  contains
    procedure :: new ! initialise server, bind socket, start listener thread
    procedure :: kill ! signal workers, join thread, destroy mutex, free memory
    procedure :: queue_task ! submit a task request to the listener thread
    procedure :: get_port ! return the TCP port being listened on
    procedure :: get_host_ips ! return the local IP address list
    procedure :: get_n_active_workers ! number of currently connected/registered workers
    procedure :: set_warmup_cooldown_enabled ! enable/disable listener-side warmup/cooldown autoscaling
    procedure :: claim_warmup_worker_ids ! claim and clear pending warm-up worker slot requests
    procedure :: mark_worker_slots_launch_pending ! mark worker slots as launch-pending prior to scheduler submission
    procedure :: is_running ! .true. while the listener thread is active
end type persistent_worker_server

contains

    ! In a forked child: forgets the persistent-worker server the parent started, without stopping
    ! it or signalling its threads, which run in the parent only. The child's copies of the
    ! server's sockets are closed, so it never reads or writes on the parent's connections, and the
    ! server's mutex, copied in whatever state the parent's threads held it, is never touched. A
    ! queue environment made afterwards connects as a client (worker_server) or starts its own.
    subroutine forget_inherited_persistent_worker()
        if( associated(persistent_worker%server) )then
            call persistent_worker%server%ipc_socket_server%forget_inherited()
            call persistent_worker%server%ipc_socket_client%kill()
            nullify(persistent_worker%server)
        endif
        persistent_worker%n_workers       = 0
        persistent_worker%nthr_per_worker = 0
        call persistent_worker%launch_backend%kill()
    end subroutine forget_inherited_persistent_worker

    ! Initialise shared state and the mutex, then start the listener (bind + pthread), or with client_only
    ! ("host:port") only connect to an existing server. n_workers = worker slots, nthr_workers = threads
    ! per worker (both > 0). No-op if already running.
    subroutine new( self, n_workers, nthr_workers, client_only, enable_warmup_cooldown )
        class(persistent_worker_server), intent(inout) :: self
        integer,                         intent(in)    :: n_workers
        integer,                         intent(in)    :: nthr_workers
        type(string), optional,          intent(in)    :: client_only
        logical,      optional,          intent(in)    :: enable_warmup_cooldown
        integer(kind=c_int)   :: rc
        character(len=STDLEN) :: addr_char, host_part, port_part
        integer               :: sep, ios
        if( n_workers < 1 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER new: n_workers must be > 0; got ', n_workers
            return
        end if
        if( nthr_workers < 1 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER new: nthr_workers must be > 0; got ', nthr_workers
            return
        end if
        if( associated(self%worker_data) .or. associated(self%listener_args) ) then
            if( DEBUG ) write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER new: listener already running; no-op'
            return
        end if
        allocate(self%listener_args)
        allocate(self%worker_data)
        ! Initialise the mutex here — ipc_tcp_socket borrows listener_args by pointer
        ! and must not init/destroy the mutex itself (symmetric with kill()).
        rc = c_pthread_mutex_init(self%listener_args%mutex)
        if( rc /= 0 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER new: c_pthread_mutex_init failed, rc=', rc
            deallocate(self%listener_args)
            deallocate(self%worker_data)
            nullify(self%listener_args)
            nullify(self%worker_data)
            return
        end if
        self%worker_data%n_workers  = n_workers      
        self%worker_data%nthr_per_worker = nthr_workers
        self%worker_data%queue_pressure_workers_required = 0
        self%worker_data%queue_pressure_below_since = 0
        self%worker_data%queue_pressure_above_since = 0
        self%worker_data%n_warmup_worker_ids = 0
        self%worker_data%warmup_worker_ids = 0
        self%worker_data%launch_pending_worker_ids = .false.
        if( n_workers > TASK_QUEUE_SIZE ) then
            write(logfhandle,'(A,I0,A,I0)') '>>> PERSISTENT_WORKER_SERVER new: n_workers exceeds warmup slot tracking capacity, n_workers=', &
                n_workers, ' max=', TASK_QUEUE_SIZE
        end if
        if( present(enable_warmup_cooldown) ) then
            self%worker_data%enable_warmup_cooldown = enable_warmup_cooldown
        else
            self%worker_data%enable_warmup_cooldown = .false.
        end if
        self%n_workers              = n_workers
        self%nthr_workers           = nthr_workers
        self%listener_args%data_ptr = c_loc(self%worker_data)
        if( present(client_only) ) then
            ! client_only is expected as "hostlist:port" from qsys_env%get_persistent_worker_server_address.
            addr_char = trim(client_only%to_char())
            sep       = index(addr_char, ':', back=.true.)
            if( sep <= 1 .or. sep >= len_trim(addr_char) ) then
                write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER new: invalid client_only address: ', trim(addr_char)
                self%port     = 0
                self%host_ips = ''
            else
                host_part = adjustl(addr_char(:sep-1))
                port_part = adjustl(addr_char(sep+1:len_trim(addr_char)))
                read(port_part, *, iostat=ios) self%port
                if( ios /= 0 .or. self%port <= 0 ) then
                    write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER new: invalid client_only port in address: ', trim(addr_char)
                    self%port     = 0
                    self%host_ips = ''
                else
                    self%host_ips = trim(host_part)
                    write(logfhandle,'(A,A,A,I0)') '>>> PERSISTENT_WORKER_SERVER new: client-only mode using server ', &
                        trim(host_part), ':', self%port
                end if
            end if
            call self%ipc_socket_client%new(self%host_ips, self%port)
        else
            call self%ipc_socket_server%new(c_funloc(worker_listener_thread), c_loc(self%listener_args))
            write(logfhandle,'(A)') '>>> PERSISTENT_WORKER: SERVER STARTED'
            self%port     = self%ipc_socket_server%get_port()
            self%host_ips = self%ipc_socket_server%get_server_ips()
            if( self%host_ips%strlen_trim() == 0 ) self%host_ips = '127.0.0.1'
            ! The owner submits to its own listener, including on an offline host.
            call self%ipc_socket_client%new(string('127.0.0.1'), self%port)
        end if
        write(logfhandle,'(A)') '>>> PERSISTENT_WORKER: DISPATCH CLIENT CONNECTED'
    end subroutine new

    ! Stop the server: set l_terminate, wait until every registered worker has been sent TERMINATE
    ! (at most KILL_WAIT_TIME_US), join the listener thread, destroy the mutex, free the shared state.
    subroutine kill( self )
        class(persistent_worker_server), intent(inout) :: self
        integer(kind=c_int) :: rc
        integer             :: n_to_terminate, n_told, waited_us
        self%nthr_workers = 0
        self%job_count    = 0
        ! host_ips%kill is a no-op when the string was never allocated, so this is safe
        ! to call unconditionally before the null-pointer guard below.
        call self%host_ips%kill()
        if( allocated(self%startup_status) ) deallocate(self%startup_status)
        if( .not. associated(self%listener_args) .or. .not. associated(self%worker_data) ) then
            ! Listener was never started; clean up what we can.
            call self%ipc_socket_server%kill()
            self%port = 0
            return
        end if
        ! Signal the listener thread; it will forward TERMINATE to each worker on its next heartbeat.
        rc = c_pthread_mutex_lock(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER kill: mutex_lock failed, rc=', rc
        self%worker_data%l_terminate      = .true.
        self%worker_data%n_terminate_sent = 0
        n_to_terminate                    = self%worker_data%n_active_workers
        rc = c_pthread_mutex_unlock(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER kill: mutex_unlock failed, rc=', rc
        ! With no registered workers there is nothing to wait for.
        waited_us = 0
        do while( n_to_terminate > 0 .and. waited_us < KILL_WAIT_TIME_US )
            rc = c_pthread_mutex_lock(self%listener_args%mutex)
            n_told = self%worker_data%n_terminate_sent
            rc = c_pthread_mutex_unlock(self%listener_args%mutex)
            if( n_told >= n_to_terminate ) exit
            rc = c_usleep(KILL_POLL_TIME_US)
            waited_us = waited_us + KILL_POLL_TIME_US
        end do
        call self%ipc_socket_server%kill()
        self%port = 0 ! zero only after listener thread has been joined
        call self%ipc_socket_client%kill() ! close the dispatch client connection
        ! Destroy the mutex here — ipc_tcp_socket borrows the mutex by pointer;
        ! the owner (this type) must destroy it only after the listener thread has
        ! been joined (which ipc_socket_server%kill() guarantees above).
        rc = c_pthread_mutex_destroy(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER kill: mutex_destroy failed, rc=', rc
        deallocate(self%worker_data)
        nullify(self%worker_data)
        deallocate(self%listener_args)
        nullify(self%listener_args)
    end subroutine kill

    ! Submit `task` to the listener thread over the server's own client connection.
    ! Queue selection is encoded in task%priority (.true. => high-priority queue,
    ! .false. => normal-priority queue).
    ! Returns .false. if the task's script cannot be run (path_fault), if no valid status reply is received
    ! or if the listener rejects the task. The client may send the task more than once; its submitter and
    ! submission time let the listener queue it once.
    function queue_task( self, task, priority ) result( queued )
        class(persistent_worker_server),           intent(inout) :: self
        type(qsys_persistent_worker_message_task), intent(inout) :: task
        type(string),                              intent(in)    :: priority
        character(len=:),       allocatable :: snd_buffer, fault
        character(kind=c_char), target      :: rcv_buffer(TCP_BUFSZ)
        logical                                     :: queued
        type(qsys_persistent_worker_message_status) :: status_reply
        integer                                     :: nread, expected_status_bytes
        logical                                     :: sent
        queued = .false.
        fault  = task%path_fault()
        if( len(fault) > 0 )then
            write(logfhandle,'(4A)') '>>> PERSISTENT_WORKER_SERVER queue_task: task refused, ', fault, ': ', trim(task%script_path)
            return
        endif
        task%submitter_pid = int(c_getpid())
        task%submitted_ns  = monotonic_ns()
        task%msg_type = WORKER_NEW_TASK_MSG ! set the message type for the listener to identify this as a new task submission from the master
        if( DEBUG ) write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER queue_task: requested priority ', priority%to_char()
        call task%serialise(snd_buffer) ! serialize the task into a wire buffer for sending to the listener thread
        call self%ipc_socket_client%send_recv_msg(snd_buffer, rcv_buffer, sent, nread) ! send the task as a message and wait for the reply
        if( .not. sent .or. nread < 1 ) then
            write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER queue_task: no reply from listener; task dropped'
            return
        end if
        expected_status_bytes = storage_size(status_reply) / 8
        if( nread < expected_status_bytes ) then
            write(logfhandle,'(A,I0,A,I0)') '>>> PERSISTENT_WORKER_SERVER queue_task: short status reply nread=', nread, &
                    ' expected>=', expected_status_bytes
            return
        end if
        ! Listener replies with a status message; validate type before consuming status.
        status_reply = transfer(rcv_buffer, status_reply)
        if( status_reply%msg_type /= WORKER_STATUS_MSG ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER queue_task: unexpected reply msg_type=', status_reply%msg_type
            return
        end if
        queued = ( status_reply%status == WORKER_STATUS_IDLE )
        if( .not. queued ) &
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER queue_task: listener rejected task, status=', status_reply%status
    end function queue_task

    ! Return the TCP port the server is listening on, or 0 if not running.
    function get_port( self ) result ( port )
        class(persistent_worker_server), intent(in) :: self
        integer :: port
        port = self%port
    end function get_port

    ! Return the comma-separated list of local IP addresses for this host.
    function get_host_ips( self ) result ( host_ips )
        class(persistent_worker_server), intent(in) :: self
        type(string) :: host_ips
        host_ips = self%host_ips
    end function get_host_ips

    ! Return the number of currently connected/registered workers (live identity),
    ! refreshed on every worker heartbeat. Returns 0 when server state is unavailable.
    function get_n_active_workers( self ) result( n_active_workers )
        class(persistent_worker_server), intent(in) :: self
        integer             :: n_active_workers
        integer(kind=c_int) :: rc
        n_active_workers = 0
        if( .not. associated(self%listener_args) .or. .not. associated(self%worker_data) ) return
        rc = c_pthread_mutex_lock(self%listener_args%mutex)
        if( rc /= 0 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER get_n_active_workers: mutex_lock failed, rc=', rc
            return
        end if
        n_active_workers = self%worker_data%n_active_workers
        rc = c_pthread_mutex_unlock(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER get_n_active_workers: mutex_unlock failed, rc=', rc
    end function get_n_active_workers

    ! Enable or disable listener-side warmup/cooldown autoscaling.
    subroutine set_warmup_cooldown_enabled( self, enabled )
        class(persistent_worker_server), intent(inout) :: self
        logical,                         intent(in)    :: enabled
        integer(kind=c_int) :: rc
        if( .not. associated(self%listener_args) .or. .not. associated(self%worker_data) ) return
        rc = c_pthread_mutex_lock(self%listener_args%mutex)
        if( rc /= 0 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER set_warmup_cooldown_enabled: mutex_lock failed, rc=', rc
            return
        end if
        self%worker_data%enable_warmup_cooldown = enabled
        if( .not. enabled ) then
            self%worker_data%queue_pressure_below_since = 0
            self%worker_data%queue_pressure_above_since = 0
            self%worker_data%n_warmup_worker_ids        = 0
            self%worker_data%warmup_worker_ids          = 0
        end if
        rc = c_pthread_mutex_unlock(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER set_warmup_cooldown_enabled: mutex_unlock failed, rc=', rc
    end subroutine set_warmup_cooldown_enabled

    ! Claim and clear pending warm-up slot requests generated by the listener.
    ! Returns the requested worker slot ids in \\p worker_ids and count in \\p n_claimed.
    subroutine claim_warmup_worker_ids( self, worker_ids, n_claimed )
        class(persistent_worker_server), intent(inout) :: self
        integer, allocatable,            intent(inout) :: worker_ids(:)
        integer,                         intent(out)   :: n_claimed
        integer             :: i_claim
        integer(kind=c_int) :: rc
        n_claimed = 0
        if( allocated(worker_ids) ) deallocate(worker_ids)
        if( .not. associated(self%listener_args) .or. .not. associated(self%worker_data) ) then
            allocate(worker_ids(0))
            return
        end if
        rc = c_pthread_mutex_lock(self%listener_args%mutex)
        if( rc /= 0 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER claim_warmup_worker_ids: mutex_lock failed, rc=', rc
            allocate(worker_ids(0))
            return
        end if
        n_claimed = self%worker_data%n_warmup_worker_ids
        allocate(worker_ids(n_claimed))
        if( n_claimed > 0 ) then
            worker_ids = self%worker_data%warmup_worker_ids(1:n_claimed)
            do i_claim = 1, n_claimed
                if( worker_ids(i_claim) >= 1 .and. worker_ids(i_claim) <= size(self%worker_data%launch_pending_worker_ids) ) then
                    self%worker_data%launch_pending_worker_ids(worker_ids(i_claim)) = .true.
                end if
            end do
            self%worker_data%warmup_worker_ids(1:n_claimed) = 0
        end if
        self%worker_data%n_warmup_worker_ids = 0
        rc = c_pthread_mutex_unlock(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER claim_warmup_worker_ids: mutex_unlock failed, rc=', rc
        ! Check shared files outside the mutex. A queued script has no exit file, however long
        ! it waits for an allocation. Once a worker registers, normal pool management takes over.
        if( allocated(self%startup_status) )then
            if( self%get_n_active_workers() > 0 )then
                deallocate(self%startup_status)
                return
            endif
            do i_claim = 1, size(self%startup_status)
                if( .not. file_exists(self%startup_status(i_claim)) ) return
            enddo
            THROW_HARD('All persistent workers exited before registration. Check workers/stderrout and the server addresses.')
        endif
    end subroutine claim_warmup_worker_ids

    ! Mark worker slots as launch-pending (submitted but not yet connected).
    ! Used to prevent duplicate warm-up submissions while scheduler queueing is delayed.
    subroutine mark_worker_slots_launch_pending( self, worker_ids )
        class(persistent_worker_server), intent(inout) :: self
        integer,                         intent(in)    :: worker_ids(:)
        integer             :: i_mark, wid
        integer(kind=c_int) :: rc
        if( .not. associated(self%listener_args) .or. .not. associated(self%worker_data) ) return
        if( size(worker_ids) < 1 ) return
        rc = c_pthread_mutex_lock(self%listener_args%mutex)
        if( rc /= 0 ) then
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER mark_worker_slots_launch_pending: mutex_lock failed, rc=', rc
            return
        end if
        do i_mark = 1, size(worker_ids)
            wid = worker_ids(i_mark)
            if( wid >= 1 .and. wid <= size(self%worker_data%launch_pending_worker_ids) ) then
                self%worker_data%launch_pending_worker_ids(wid) = .true.
            end if
        end do
        rc = c_pthread_mutex_unlock(self%listener_args%mutex)
        if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER mark_worker_slots_launch_pending: mutex_unlock failed, rc=', rc
    end subroutine mark_worker_slots_launch_pending

    ! Return .true. while the listener thread is active (port > 0).
    function is_running( self ) result ( running )
        class(persistent_worker_server), intent(in) :: self
        logical :: running
        running = self%port > 0
    end function is_running

    ! ------------------------------------------------------------------
    ! Listener pthread body (bind(c) — spawned by ipc_tcp_socket)
    ! ------------------------------------------------------------------

    ! Accept-loop pthread.  Receives messages from workers, updates shared
    ! persistent_worker_data, and dispatches tasks or TERMINATE replies.
    !
    ! Critical section strategy:
    !   - Lock args%mutex to read/update status and select a task.
    !   - Copy the selected task to local dispatch_task.
    !   - Unlock BEFORE calling send_reply so the mutex is never held
    !     during a blocking network write.
    subroutine worker_listener_thread( arg_ptr ) bind(c)
        type(c_ptr), value, intent(in) :: arg_ptr
        type(listener_args),                            pointer     :: args
        type(persistent_worker_data),                   pointer     :: status
        type(qsys_persistent_worker_message_heartbeat), allocatable :: workers(:)
        character(len=:),                               allocatable :: msg, send_buffer
        type(framed_pipe),                              allocatable :: conns(:), conns_tmp(:) ! conns(i): the frames of fds(i)
        type(c_pollfd),                                 allocatable :: fds(:), fds_tmp(:)
        type(qsys_persistent_worker_message_heartbeat) :: heartbeat_msg
        type(qsys_persistent_worker_message_status)    :: status_msg
        type(qsys_persistent_worker_message_task)      :: dispatch_task
        type(qsys_persistent_worker_message_task), allocatable :: tasks_priority_high(:), tasks_priority_norm(:), tasks_priority_low(:)
        type(qsys_persistent_worker_message_terminate) :: terminate_msg
        integer(kind=c_int)                            :: rc, conn_fd
        integer(int64), allocatable :: remembered_ns(:)
        integer,        allocatable :: remembered_pid(:)
        integer :: nread, buffer_type, i, j, worker_id, nready, nfds, frame_status, n_remembered
        integer :: n_high, n_norm, n_low, nthr_avail, sweep_counter, job_count
        logical :: ok, replied, shutdown, has_task, send_terminate

        ! ------------------------------------------------------------------
        ! Initialise Fortran pointers from C void* arguments
        ! ------------------------------------------------------------------
        if( .not. c_associated(arg_ptr) ) return
        call c_f_pointer(arg_ptr, args)
        if( c_associated(args%data_ptr) ) call c_f_pointer(args%data_ptr, status)
        if( .not. associated(status) ) then
            ! Misconfigured call-site; signal ready so the parent does not hang.
            write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: status pointer null — aborting thread'
            call signal_ready(args)
            return
        end if
        if( status%n_workers < 1 ) then
            ! Misconfigured call-site; signal ready so the parent does not hang.
            write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: invalid n_workers = ', status%n_workers
            call signal_ready(args)
            return
        end if
        allocate(conns(status%n_workers + 10))
        allocate(remembered_pid(N_REMEMBERED_TASKS), source=0)
        allocate(remembered_ns(N_REMEMBERED_TASKS),  source=0_int64)
        n_remembered = 0
        allocate(fds(status%n_workers + 10)) ! +1 for server_fd, +1 for kill-sentinel connection from ipc_socket_server%kill()
        allocate(workers(status%n_workers))
        ! The three queues would exceed a macOS pthread's default stack.
        allocate(tasks_priority_high(TASK_QUEUE_SIZE), tasks_priority_norm(TASK_QUEUE_SIZE), tasks_priority_low(TASK_QUEUE_SIZE))
        fds(1)%fd     = args%fd
        fds(1)%events = POLLIN
        nfds          = 1
        shutdown      = .false.
        n_high        = 0
        n_norm        = 0
        n_low         = 0
        sweep_counter = 0
        job_count     = 0
        allocate( character(len=TCP_BUFSZ) :: send_buffer ) ! pre-alloc; serialise reallocates if a different size is needed
        ! Signal the parent thread that we are ready to accept connections.
        call signal_ready(args)

        ! ------------------------------------------------------------------
        ! Accept loop: one iteration per poll wakeup
        ! ------------------------------------------------------------------
        accept_loop: do
            ! Wait for activity on any fd.
            call poll_fds(fds, nfds, POLL_TIMEOUT_MS, nready)
            if( nready == 0 ) cycle accept_loop ! timeout — no activity
            if( nready < 0 ) then
                write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: c_poll failed, rc=', nready
                exit accept_loop
            end if

            ! Rate-limited dead-fd sweep: only every SWEEP_PERIOD wakeups to amortise
            ! the fd_is_healthy syscall cost (~poll+recv per idle fd).
            sweep_counter = sweep_counter + 1

            ! ---- New incoming connection on the listening socket ----------
            if( iand(fds(1)%revents, POLLIN) /= 0_c_short ) then
                call add_connection()
            end if

            ! ---- Process readable client fds (skip server fd at index 1) --
            i = 2
            do while( i <= nfds )
                if( iand(fds(i)%revents, POLLIN) == 0_c_short ) then
                    i = i + 1
                    cycle
                end if
                conn_fd = fds(i)%fd
                replied = .false.

                frame_status = conns(i)%receive_frame(msg)
                if( frame_status == FRAME_NONE ) then ! the rest of the message is still on its way
                    i = i + 1
                    cycle
                end if
                if( frame_status == FRAME_OK ) then
                    if( len(msg) < MSG_TYPE_BYTES ) frame_status = FRAME_BAD_LENGTH
                end if
                if( frame_status /= FRAME_OK ) then
                    if( DEBUG .or. frame_status /= FRAME_EOF ) write(logfhandle,'(A,I0,A,I0)') &
                        '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: closing fd ', conn_fd, ', frame status ', frame_status
                    call drop_connection(i)
                    cycle ! recheck slot i (now holds what was the last connection)
                end if
                nread     = len(msg)
                worker_id = -1

                buffer_type = transfer(msg(1:MSG_TYPE_BYTES), buffer_type)
                if( DEBUG ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: received message of type ', buffer_type
                select case(buffer_type)

                        ! ---- Server-side TERMINATE (from kill()) ------------------
                    case(WORKER_TERMINATE_MSG)
                        call handle_terminate_msg()
                        exit ! exit while loop; shutdown flag exits accept_loop below

                        ! ---- Heartbeat from a remote worker -----------------------
                    case(WORKER_HEARTBEAT_MSG)
                        call handle_heartbeat_msg()

                    case(WORKER_NEW_TASK_MSG)
                        call handle_new_task_msg()
                        ! ---- Unknown message type ---------------------------------
                    case default
                        call handle_unknown_msg()
                end select

                ! If nothing was sent yet, reply with an idle status message
                if( .not. replied ) call send_idle_reply()
                if( conns(i)%get_pending_bytes() == 0 ) i = i + 1 ! poll does not report bytes already read
            end do

            if( sweep_counter >= SWEEP_PERIOD ) then
                sweep_counter = 0
                i = 2
                do while( i <= nfds )
                    if( iand(fds(i)%revents, POLLIN) /= 0_c_short ) then
                        i = i + 1 ! has data — skip health check, handle below
                    else if( .not. fd_is_healthy(fds(i)%fd) ) then
                        if( DEBUG ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: closing dead fd ', fds(i)%fd
                        call drop_connection(i)
                    else
                        i = i + 1
                    end if
                end do
            end if

            if( shutdown .and. DEBUG ) write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: shutdown flag set — exiting accept loop'
            if( shutdown ) exit accept_loop
        end do accept_loop

        ! Close any remaining accepted client sockets before releasing the poll set.
        do i = 2, nfds
            rc = c_close(fds(i)%fd)
        end do

        deallocate(fds, conns)
        deallocate(remembered_pid, remembered_ns)
        deallocate(workers)
        deallocate(tasks_priority_high, tasks_priority_norm, tasks_priority_low)
        deallocate(send_buffer)

    contains
        ! ------------------------------------------------------------------
        ! Internal helpers
        ! ------------------------------------------------------------------

        ! Compact `queue` in-place; only scans the first n_active entries.
        ! Updates n_active to the new active count on return.
        subroutine pack_task_queue( queue, n_active )
            type(qsys_persistent_worker_message_task), intent(inout) :: queue(:)
            integer,                                   intent(inout) :: n_active
            integer :: ii, jj
            jj = 0
            do ii = 1, n_active
                if( queue(ii)%job_id > 0 .and. queue(ii)%end_time == 0 ) then
                    jj = jj + 1
                    if( jj /= ii ) queue(jj) = queue(ii)
                end if
            end do
            do ii = jj + 1, n_active
                queue(ii) = qsys_persistent_worker_message_task()
            end do
            n_active = jj
        end subroutine pack_task_queue

        ! Recompute queue pressure as workers required to run all queued jobs.
        ! Uses queued task thread demand divided by configured nthr_per_worker.
        ! Caller must hold args%mutex.
        subroutine update_queue_pressure()
            integer :: k, nthr_total_queued, nthr_total_running, nthr_per_worker_cfg
            nthr_total_queued = 0
            do k = 1, n_high
                if( tasks_priority_high(k)%job_id > 0 .and. tasks_priority_high(k)%end_time == 0 ) then
                    nthr_total_queued = nthr_total_queued + max(1, tasks_priority_high(k)%nthr)
                end if
            end do
            do k = 1, n_norm
                if( tasks_priority_norm(k)%job_id > 0 .and. tasks_priority_norm(k)%end_time == 0 ) then
                    nthr_total_queued = nthr_total_queued + max(1, tasks_priority_norm(k)%nthr)
                end if
            end do
            do k = 1, n_low
                if( tasks_priority_low(k)%job_id > 0 .and. tasks_priority_low(k)%end_time == 0 ) then
                    nthr_total_queued = nthr_total_queued + max(1, tasks_priority_low(k)%nthr)
                end if
            end do
            ! Also account for threads already consumed by tasks dispatched to workers
            ! on prior heartbeats — once dispatched, a task's queue slot is cleared
            ! (job_id = 0) and it no longer contributes to nthr_total_queued above, but
            ! it is still real demand until the worker reports it finished.
            nthr_total_running = 0
            do k = 1, size(workers)
                if( workers(k)%worker_uid /= '' ) nthr_total_running = nthr_total_running + workers(k)%nthr_used
            end do
            nthr_per_worker_cfg = max(1, status%nthr_per_worker)
            if( nthr_total_queued + nthr_total_running > 0 ) then
                status%queue_pressure_workers_required = &
                    (nthr_total_queued + nthr_total_running + nthr_per_worker_cfg - 1) / nthr_per_worker_cfg
            else
                status%queue_pressure_workers_required = 0
            end if

        end subroutine update_queue_pressure

        ! Return the index of the first pending, unsubmitted task in `queue`
        ! (among the first n_active entries) that fits within nthr_avail threads.
        ! Returns 0 if no eligible task is found.
        integer function find_first_dispatchable( queue, n_active, nthr_avail_in )
            type(qsys_persistent_worker_message_task), intent(in) :: queue(:)
            integer,                                   intent(in) :: n_active
            integer,                                   intent(in) :: nthr_avail_in
            integer :: k
            find_first_dispatchable = 0
            do k = 1, n_active
                if( queue(k)%job_id > 0 .and. .not. queue(k)%submitted .and. &
                    queue(k)%nthr <= nthr_avail_in ) then
                    find_first_dispatchable = k
                    return
                end if
            end do
        end function find_first_dispatchable

        ! Lock the listener mutex, set args%ready=1, and unlock.
        ! Centralises the three-line lock/set/unlock repeated at each early-exit path.
        subroutine signal_ready( a )
            type(listener_args), intent(inout) :: a
            integer(kind=c_int) :: r
            r = c_pthread_mutex_lock(a%mutex)
            a%ready = 1
            r = c_pthread_mutex_unlock(a%mutex)
        end subroutine signal_ready

        ! Accept the waiting connection and give it a slot of its own. Its socket does not block, so
        ! that a peer which stops in the middle of a message holds up nobody else.
        subroutine add_connection()
            if( nfds == size(fds) ) then
                allocate(fds_tmp(size(fds) * 2), conns_tmp(size(fds) * 2))
                fds_tmp(1:nfds)   = fds
                conns_tmp(1:nfds) = conns
                call move_alloc(fds_tmp, fds)
                call move_alloc(conns_tmp, conns)
            end if
            conn_fd = c_accept(fds(1)%fd)
            if( conn_fd < 0 ) then
                write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: c_accept failed, rc=', conn_fd
                return
            end if
            rc = fd_set_nonblock(conn_fd, 1_c_int)
            if( rc /= 0 ) then
                write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: fd_set_nonblock failed, rc=', rc
                rc = c_close(conn_fd)
                return
            end if
            nfds = nfds + 1
            fds(nfds)%fd      = conn_fd
            fds(nfds)%events  = POLLIN
            fds(nfds)%revents = 0_c_short
            call conns(nfds)%new(int(conn_fd), int(conn_fd), TCP_BUFSZ, no_sigpipe=.true.)
            call conns(nfds)%limit_partial_frames(MAX_PARTIAL_RETRIES)
            call clear_stale_registry_entry() ! evict any stale workers entry using this fd
            if( DEBUG ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: accepted new connection, fd=', conn_fd
        end subroutine add_connection

        ! Close connection k and move the last one into its slot.
        subroutine drop_connection( k )
            integer, intent(in) :: k
            call clear_registry_entry_by_fd(fds(k)%fd)
            rc = c_close(fds(k)%fd)
            if( k < nfds ) then
                fds(k)   = fds(nfds)
                conns(k) = conns(nfds)
            end if
            call conns(nfds)%kill()
            nfds = nfds - 1
        end subroutine drop_connection

        ! Send send_buffer as the reply on the connection being served.
        subroutine send_reply()
            ok = conns(i)%send_frame(send_buffer) == SEND_OK
        end subroutine send_reply

        ! Reply with a status code alone.
        subroutine send_status( code )
            integer, intent(in) :: code
            call status_msg%new()
            status_msg%status = code
            call status_msg%serialise(send_buffer)
            call send_reply()
            call status_msg%kill()
            replied = .true.
        end subroutine send_status

        ! Whether this submission was already queued: its reply was late or lost, and the client sent it again.
        logical function is_repeated( task )
            type(qsys_persistent_worker_message_task), intent(in) :: task
            is_repeated = .false.
            if( task%submitted_ns == 0 ) return ! not named by queue_task
            is_repeated = any(remembered_ns == task%submitted_ns .and. remembered_pid == task%submitter_pid)
        end function is_repeated

        ! Remember a queued submission in place of the oldest one.
        subroutine remember( task )
            type(qsys_persistent_worker_message_task), intent(in) :: task
            integer :: slot
            slot = modulo(n_remembered, N_REMEMBERED_TASKS) + 1
            remembered_pid(slot) = task%submitter_pid
            remembered_ns(slot)  = task%submitted_ns
            n_remembered         = slot
        end subroutine remember

        ! Send a WORKER_STATUS_IDLE reply when no handler set replied=.true.
        ! All variables accessed via host association from worker_listener_thread.
        subroutine send_idle_reply()
            if( DEBUG ) then
                if( worker_id > 0 ) then
                    write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER no tasks available for worker ', int2str(worker_id)
                else
                    write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER no tasks available (non-heartbeat or unknown worker)'
                end if
            end if
            call send_status(WORKER_STATUS_IDLE)
        end subroutine send_idle_reply

        ! Handle an unrecognised message type: log it and reply with WORKER_STATUS_ERROR.
        ! All variables accessed via host association from worker_listener_thread.
        subroutine handle_unknown_msg()
            write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: unknown message type: ', int2str(buffer_type)
            call send_status(WORKER_STATUS_ERROR)
        end subroutine handle_unknown_msg

        ! Enqueue a WORKER_NEW_TASK_MSG from queue_task: assign job_id and append to the high (priority)
        ! or normal queue; queues and job_count are listener-local, so no mutex. Replies STATUS idle when
        ! queued, now or by an earlier copy of the same submission, error when the queue is full or the record has
        ! another size; dispatch happens on a later heartbeat.
        subroutine handle_new_task_msg()
            type(qsys_persistent_worker_message_task) :: new_task
            integer                                   :: slot, n_effective_workers, warmup_deficit
            logical                                   :: enqueued_high
            if( nread /= int(sizeof(new_task)) ) then
                write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER unexpected task size: ', nread
                call send_status(WORKER_STATUS_ERROR)
                return
            end if
            new_task = transfer(msg, new_task)
            if( is_repeated(new_task) ) then
                write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER task sent again, already queued: ', trim(new_task%script_path)
                call send_status(WORKER_STATUS_IDLE)
                return
            end if
            slot     = 0
            enqueued_high = .false.
            ! task queues and job_count are thread-local — no mutex needed
            job_count       = job_count + 1
            new_task%job_id = job_count
            if( new_task%priority ) then
                if( n_high < TASK_QUEUE_SIZE ) then
                    n_high = n_high + 1
                    tasks_priority_high(n_high) = new_task
                    slot = n_high
                    enqueued_high = .true.
                end if
            else
                if( n_norm < TASK_QUEUE_SIZE ) then
                    n_norm = n_norm + 1
                    tasks_priority_norm(n_norm) = new_task
                    slot = n_norm
                end if
            end if
            if( slot > 0 ) then
                if( DEBUG ) then
                    if( enqueued_high ) then
                        write(logfhandle,'(A,A,A,A)') '>>> PERSISTENT_WORKER_SERVER queued job_id ', int2str(new_task%job_id), &
                                ' in high-priority slot ', int2str(slot)
                    else
                        write(logfhandle,'(A,A,A,A)') '>>> PERSISTENT_WORKER_SERVER queued job_id ', int2str(new_task%job_id), &
                                ' in normal-priority slot ', int2str(slot)
                    end if
                end if
            else
                if( DEBUG ) then
                    if( new_task%priority ) then
                        write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER high-priority queue full; dropped job_id ', int2str(new_task%job_id)
                    else
                        write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER normal-priority queue full; dropped job_id ', int2str(new_task%job_id)
                    end if
                end if
            end if
            rc = c_pthread_mutex_lock(args%mutex)
            if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER handle_new_task_msg: mutex_lock failed, rc=', rc
            call update_queue_pressure()
            if( status%enable_warmup_cooldown ) then
                n_effective_workers = count_effective_workers()
                warmup_deficit = status%queue_pressure_workers_required - n_effective_workers
                if( warmup_deficit > 0 ) then
                    call set_warmup_request(warmup_deficit)
                    status%queue_pressure_above_since = 0
                    write(logfhandle,'(A,I0,A,I0,A,I0)') '>>> PERSISTENT_WORKER_SERVER enqueue-triggered warmup request workers=', &
                        status%n_warmup_worker_ids, ' effective_workers=', n_effective_workers, ' required_workers=', &
                        status%queue_pressure_workers_required
                end if
            end if
            rc = c_pthread_mutex_unlock(args%mutex)
            if( rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER handle_new_task_msg: mutex_unlock failed, rc=', rc
            ! Reply with idle only when enqueued; queue-full returns error so queue_task can fail.
            if( slot > 0 ) then
                call remember(new_task)
                call send_status(WORKER_STATUS_IDLE)
            else
                call send_status(WORKER_STATUS_ERROR)
            end if
        end subroutine handle_new_task_msg

        ! Handle a WORKER_TERMINATE_MSG: acknowledge the kill signal sent by
        ! ipc_socket_server%kill(), reply to the sentinel connection, and set
        ! shutdown=.true. so the caller exits the do-while loop.
        ! All variables accessed via host association from worker_listener_thread.
        subroutine handle_terminate_msg()
            if( DEBUG ) write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: received TERMINATE — exiting'
            call terminate_msg%new()
            terminate_msg%msg_type = WORKER_TERMINATE_MSG
            call terminate_msg%serialise(send_buffer)
            call send_reply()
            if( .not. ok ) write(logfhandle,'(A)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: reply failed for TERMINATE'
            call terminate_msg%kill()
            shutdown = .true.
        end subroutine handle_terminate_msg

        ! Scan the workers registry and clear any entry whose fd matches conn_fd.
        ! Called at accept time to evict stale entries when the OS reuses an fd number
        ! after a worker disconnect.  workers is thread-local so no mutex is needed for
        ! the registry itself, but the externally-visible n_active_workers count must
        ! be refreshed under the mutex whenever an entry is actually evicted, otherwise
        ! it can go stale if no further heartbeat ever arrives (e.g. the last worker
        ! disconnecting).
        subroutine clear_stale_registry_entry()
            integer :: k, my_rc
            logical :: evicted
            evicted = .false.
            do k = 1, size(workers)
                if( workers(k)%fd == conn_fd .and. workers(k)%worker_uid /= '' ) then
                    if( DEBUG ) write(logfhandle,'(A,I0,A,I0,A)') '>>> PERSISTENT_WORKER_SERVER: evicting stale registry entry fd=', &
                            conn_fd, ' (worker slot ', k, ')'
                    workers(k) = qsys_persistent_worker_message_heartbeat()
                    evicted = .true.
                end if
            end do
            if( evicted ) then
                my_rc = c_pthread_mutex_lock(args%mutex)
                if( my_rc /= 0 ) then
                    write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER clear_stale_registry_entry: mutex_lock failed, rc=', my_rc
                else
                    status%n_active_workers = count_active_workers()
                    my_rc = c_pthread_mutex_unlock(args%mutex)
                    if( my_rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER clear_stale_registry_entry: mutex_unlock failed, rc=', my_rc
                end if
            end if
        end subroutine clear_stale_registry_entry

        ! Clear a worker registry entry by server-side fd when a connection drops.
        ! workers is thread-local, but status is shared, so the writes to
        ! status%launch_pending_worker_ids and status%n_active_workers must happen
        ! under the mutex; otherwise n_active_workers can go stale if no further
        ! heartbeat ever arrives (e.g. the last worker disconnecting).
        subroutine clear_registry_entry_by_fd(fd_to_clear)
            integer, intent(in) :: fd_to_clear
            integer :: k, my_rc
            logical :: evicted
            evicted = .false.
            do k = 1, size(workers)
                if( workers(k)%fd == fd_to_clear .and. workers(k)%worker_uid /= '' ) then
                    if( DEBUG ) write(logfhandle,'(A,I0,A,I0,A)') '>>> PERSISTENT_WORKER_SERVER: clearing registry entry fd=', &
                        fd_to_clear, ' (worker slot ', k, ')'
                    workers(k) = qsys_persistent_worker_message_heartbeat()
                    evicted = .true.
                    my_rc = c_pthread_mutex_lock(args%mutex)
                    if( my_rc /= 0 ) then
                        write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER clear_registry_entry_by_fd: mutex_lock failed, rc=', my_rc
                    else
                        status%launch_pending_worker_ids(k) = .false.
                        my_rc = c_pthread_mutex_unlock(args%mutex)
                        if( my_rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER clear_registry_entry_by_fd: mutex_unlock failed, rc=', my_rc
                    end if
                end if
            end do
            if( evicted ) then
                my_rc = c_pthread_mutex_lock(args%mutex)
                if( my_rc /= 0 ) then
                    write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER clear_registry_entry_by_fd: mutex_lock failed, rc=', my_rc
                else
                    status%n_active_workers = count_active_workers()
                    my_rc = c_pthread_mutex_unlock(args%mutex)
                    if( my_rc /= 0 ) write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER clear_registry_entry_by_fd: mutex_unlock failed, rc=', my_rc
                end if
            end if
        end subroutine clear_registry_entry_by_fd

        ! Count currently registered workers with a live identity.
        integer function count_active_workers()
            integer :: k
            count_active_workers = 0
            do k = 1, size(workers)
                if( workers(k)%worker_uid /= '' ) count_active_workers = count_active_workers + 1
            end do
        end function count_active_workers

        ! Count effective worker capacity as active + launch-pending slots.
        integer function count_effective_workers()
            integer :: k
            count_effective_workers = 0
            do k = 1, size(workers)
                if( workers(k)%worker_uid /= '' ) then
                    count_effective_workers = count_effective_workers + 1
                else if( status%launch_pending_worker_ids(k) ) then
                    count_effective_workers = count_effective_workers + 1
                end if
            end do
        end function count_effective_workers

        ! Build warm-up request list from currently inactive worker slots.
        ! Caller must hold args%mutex.
        subroutine set_warmup_request( n_needed )
            integer, intent(in) :: n_needed
            integer :: k, nset
            nset = 0
            status%warmup_worker_ids = 0
            do k = 1, size(workers)
                if( workers(k)%worker_uid == '' .and. .not. status%launch_pending_worker_ids(k) ) then
                    nset = nset + 1
                    if( nset <= min(n_needed, size(status%warmup_worker_ids)) ) then
                        status%warmup_worker_ids(nset) = k
                    else
                        exit
                    end if
                end if
            end do
            status%n_warmup_worker_ids = min(nset, min(n_needed, size(status%warmup_worker_ids)))
        end subroutine set_warmup_request

        ! Register or validate the heartbeating worker in the local workers array.
        ! Sets send_terminate=.true. if the worker_id is out of range or the
        ! worker_uid does not match an existing registration (stale slot).
        ! All variables accessed via host association from worker_listener_thread.
        subroutine update_worker_registry()
            if( worker_id >= 1 .and. worker_id <= size(workers) ) then
                if( workers(worker_id)%worker_uid /= '' .and. &
                    workers(worker_id)%worker_uid /= heartbeat_msg%worker_uid ) then
                    send_terminate = .true. ! worker identity changed (possible crash/restart at same slot)
                else
                    if( workers(worker_id)%worker_uid == '' ) then
                        write(logfhandle,'(A,I0,A)') '>>> PERSISTENT_WORKER: WORKER ', worker_id, ' CONNECTED'
                    end if
                    workers(worker_id)    = heartbeat_msg
                    workers(worker_id)%fd = conn_fd ! record server-side fd; client-supplied value is ignored
                    status%launch_pending_worker_ids(worker_id) = .false.
                end if
            else
                send_terminate = .true. ! worker_id is out of range
            end if
        end subroutine update_worker_registry

        ! Process a WORKER_HEARTBEAT_MSG received on conn_fd.
        ! All variables accessed via host association from worker_listener_thread.
        ! Sets worker_id, replied; may set send_terminate, has_task.
        subroutine handle_heartbeat_msg()
            integer :: n_active_workers, n_effective_workers, warmup_deficit
            logical :: send_scale_down_terminate, cooldown_elapsed
            ! Reject a truncated or incompatible record before interpreting its thread counts.
            if( nread /= int(sizeof(heartbeat_msg)) )then
                write(logfhandle,'(A,I0)') '>>> PERSISTENT_WORKER_SERVER unexpected heartbeat size: ', nread
                call terminate_msg%new()
                call terminate_msg%serialise(send_buffer)
                call send_reply()
                call terminate_msg%kill()
                replied = .true.
                return
            endif
            heartbeat_msg  = transfer(msg, heartbeat_msg)
            worker_id      = heartbeat_msg%worker_id
            replied        = .false.
            send_terminate = .false.
            has_task       = .false.
            send_scale_down_terminate = .false.

            ! --- Critical section: read/update status and pick a task ---
            rc = c_pthread_mutex_lock(args%mutex)

            send_terminate = status%l_terminate

            ! Update worker registry (bounds-checked); its WORKER CONNECTED log line is written under the mutex.
            call update_worker_registry()
            ! Refresh the externally-visible active worker count on every heartbeat,
            ! regardless of whether warmup/cooldown autoscaling is enabled.
            status%n_active_workers = count_active_workers()

            ! Select one task with strict priority ordering if not terminating.
            ! Normal/low queues are considered only when the high-priority queue is empty.
            ! dispatch_task is re-initialised here so stale values from a prior
            ! heartbeat cannot be accidentally re-sent.
            call dispatch_task%new()
            nthr_avail = heartbeat_msg%nthr_total - heartbeat_msg%nthr_used
            if( .not. send_terminate ) then
                j = find_first_dispatchable(tasks_priority_high, n_high, nthr_avail)
                if( j > 0 ) then
                    tasks_priority_high(j)%submitted = .true.
                    dispatch_task = tasks_priority_high(j)                                      
                    tasks_priority_high(j)%job_id = 0 ! mark slot inactive to avoid re-dispatch
                    has_task = .true.
                end if
                if( .not. has_task .and. n_high == 0 ) then
                    j = find_first_dispatchable(tasks_priority_norm, n_norm, nthr_avail)
                    if( j > 0 ) then
                        tasks_priority_norm(j)%submitted = .true.
                        dispatch_task = tasks_priority_norm(j)
                        tasks_priority_norm(j)%job_id = 0 ! mark slot inactive to avoid re-dispatch
                        has_task = .true.
                    end if
                end if
                if( .not. has_task .and. n_high == 0 .and. n_norm == 0 ) then
                    j = find_first_dispatchable(tasks_priority_low, n_low, nthr_avail)
                    if( j > 0 ) then
                        tasks_priority_low(j)%submitted = .true.
                        dispatch_task = tasks_priority_low(j)
                        tasks_priority_low(j)%job_id = 0 ! mark slot inactive to avoid re-dispatch
                        has_task = .true.
                    end if
                end if
            end if

            if( has_task .and. .not. send_terminate ) then
                call pack_task_queue(tasks_priority_high, n_high)
                call pack_task_queue(tasks_priority_norm, n_norm)
                call pack_task_queue(tasks_priority_low, n_low)
            end if
            call update_queue_pressure()

            if( .not. send_terminate .and. status%enable_warmup_cooldown ) then
                n_active_workers = status%n_active_workers
                n_effective_workers = count_effective_workers()

                ! Cooldown scale-down path (require sustained surplus before terminate).
                if( status%queue_pressure_workers_required < n_active_workers ) then
                    if( status%queue_pressure_below_since <= 0 ) status%queue_pressure_below_since = heartbeat_msg%heartbeat_time
                    cooldown_elapsed = (heartbeat_msg%heartbeat_time - status%queue_pressure_below_since) >= SCALE_DOWN_COOLDOWN_S
                    if( cooldown_elapsed .and. .not. has_task .and. heartbeat_msg%nthr_used == 0 ) then
                        send_terminate = .true.
                        send_scale_down_terminate = .true.
                    end if
                else
                    status%queue_pressure_below_since = 0
                end if

                ! Warm-up path: request relaunch of inactive worker slots after a short cooldown.
                if( status%queue_pressure_workers_required > n_effective_workers ) then
                    if( status%queue_pressure_above_since <= 0 ) status%queue_pressure_above_since = heartbeat_msg%heartbeat_time
                    cooldown_elapsed = (heartbeat_msg%heartbeat_time - status%queue_pressure_above_since) >= SCALE_UP_COOLDOWN_S
                    if( cooldown_elapsed ) then
                        warmup_deficit = status%queue_pressure_workers_required - n_effective_workers
                        call set_warmup_request(warmup_deficit)
                        status%queue_pressure_above_since = heartbeat_msg%heartbeat_time
                    end if
                else
                    status%queue_pressure_above_since = 0
                    status%n_warmup_worker_ids        = 0
                    status%warmup_worker_ids           = 0
                end if
            end if

            rc = c_pthread_mutex_unlock(args%mutex)
            ! --- End of critical section ---

            ! Network replies go out after the unlock: never hold the lock during blocking socket I/O.
            if( worker_id >= 1 .and. worker_id <= status%n_workers ) then
                if( DEBUG ) &
                    write(logfhandle,'(A,I0,A,I0,A,I0,A,I0)') '>>> PERSISTENT_WORKER_SERVER heartbeat worker ', worker_id, &
                            ' time ', heartbeat_msg%heartbeat_time, &
                            ' nthr ', heartbeat_msg%nthr_used, '/', heartbeat_msg%nthr_total
            else
                write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER worker_listener_thread: ignoring out-of-range worker_id ', &
                        int2str(worker_id)
            end if

            call terminate_msg%new()
            if( send_terminate ) then
                if( send_scale_down_terminate ) then
                    write(logfhandle,'(A,I0,A,I0,A,I0,A,I0,A)') '>>> PERSISTENT_WORKER_SERVER cooldown scale-down terminating worker ', &
                        worker_id, ' after ', SCALE_DOWN_COOLDOWN_S, 's; active_workers=', n_active_workers, &
                        ' required_workers=', status%queue_pressure_workers_required
                end if
                if( DEBUG ) write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER sending TERMINATE to worker ', int2str(worker_id)
                terminate_msg%msg_type = WORKER_TERMINATE_MSG
                call terminate_msg%serialise(send_buffer)
                call send_reply() ! the worker closes the connection
                if( .not. ok ) write(logfhandle,'(A,A)') '>>> PERSISTENT_WORKER_SERVER reply failed for TERMINATE to worker ', int2str(worker_id)
                ! let kill() know one more worker has been told (counted whether or not the reply landed)
                rc = c_pthread_mutex_lock(args%mutex)
                if( status%l_terminate ) status%n_terminate_sent = status%n_terminate_sent + 1
                rc = c_pthread_mutex_unlock(args%mutex)
                call terminate_msg%kill()
                call dispatch_task%kill()
                replied = .true.
            else if( has_task ) then
                if( DEBUG ) write(logfhandle,'(A,A,A,A)') '>>> PERSISTENT_WORKER_SERVER dispatching job_id ', int2str(dispatch_task%job_id), &
                            ' to worker ', int2str(worker_id)
                call dispatch_task%serialise(send_buffer)
                call send_reply()
                if( .not. ok ) write(logfhandle,'(A,A,A,A)') '>>> PERSISTENT_WORKER_SERVER reply failed dispatching job_id ', &
                            int2str(dispatch_task%job_id), ' to worker ', int2str(worker_id)
                call terminate_msg%kill()
                call dispatch_task%kill()
                replied = .true.
            else
                call terminate_msg%kill()
                call dispatch_task%kill()
            end if
        end subroutine handle_heartbeat_msg

    end subroutine worker_listener_thread

end module simple_persistent_worker_server