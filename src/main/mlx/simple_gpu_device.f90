!@descr: the node's GPU: what it is, whether this process can use it, its description for a log, its cache's release
! The one module outside a class's device folder and its factory that names mlx-fortran (under USE_MLX): the look
! at the node happens before any device exists. Host code imports this module, never mlxf. The usability check
! is mlx-fortran's gpu_usable: four checked calls, none of which can stop the process. The look also names the
! directory of the library's cache of compiled kernels, which the library takes before its first other call.
module simple_gpu_device
use, intrinsic :: iso_fortran_env, only: int64
use simple_string,                 only: string
#ifdef USE_MLX
use, intrinsic :: iso_fortran_env, only: real32
use mlxf,                          only: mlx_array, mlx_to, mlx_last_error, mlx_metal_is_available, mlx_cuda_is_available, &
    &mlx_device_count, mlx_set_default_device, mlx_default_device, mlx_device_info_string, &
    &mlx_device_info_size, mlx_from_checked, mlx_custom_kernel, mlx_custom_kernel_spec, matmul, &
    &MLX_DEVICES, mlxf_build_description, mlxf_runtime_description, mlx_set_kernel_cache_dir, &
    &mlx_kernel_cache_dir, mlx_last_error_class, MLX_ERROR_CLASSES, mlx_synchronize, mlx_clear_cache, &
    &mlx_active_memory, mlx_cache_memory, mlx_set_cache_limit, mlx_peak_memory
#endif
implicit none

public :: gpu_device, gpu_session, gpu_support_built, release_gpu_cache, release_gpu_buffers, gpu_library_state, set_gpu_library_state
public :: gpu_memory_now, gpu_bytes_in_footprint
private

#ifdef USE_MLX
! Only a successful look permits calls into the allocator, even on a host with a GPU backend.
logical, save :: l_looked                = .false.
! whether the GPU looked at keeps its buffers in the host's memory
logical, save :: l_shares_host           = .false.
! whether a GPU session opened, or was still open, since the library's cache was last given back: a job that held
! none gives nothing back
logical, save :: l_session_since_release = .false.
! the sessions open now
integer, save :: nsessions_open          = 0
#endif

! a size or count the library does not report is -1, a name it does not report empty
type :: gpu_device
    private
    character(len=:), allocatable :: backend                     ! 'Metal', 'CUDA', 'CPU only' or 'none'
    character(len=:), allocatable :: name, architecture
    character(len=:), allocatable :: library, runtime            ! mlx-fortran's build and MLX's runtime, for the log
    character(len=:), allocatable :: why                         ! what the probe found missing, empty when nothing
    character(len=:), allocatable :: kernel_cache                ! the kernel cache's directory, 'none: ' and why, or empty (no cache)
    integer(int64)                :: memory_size       = -1
    integer(int64)                :: max_buffer_length = -1
    integer(int64)                :: max_working_set   = -1
    integer                       :: ndevices          = 0
    integer                       :: ncalls            = 0       ! the calls into the library the look made, counted whole
    logical                       :: usable            = .false. ! opens, takes an upload and evaluates
    logical                       :: kernels           = .false. ! compiles and runs a custom kernel
    logical                       :: full_products     = .false. ! the library's matrix products are full float32 (described, never required)
    logical                       :: exists            = .false.
  contains
    procedure          :: new
    procedure          :: describe
    procedure          :: is_usable
    procedure          :: has_kernels
    procedure          :: why_not
    procedure          :: kernel_cache_line
    procedure          :: memory_bytes
    procedure          :: plan_bytes
    procedure          :: largest_buffer_bytes
    procedure          :: shares_host_memory
    procedure          :: library_calls
    procedure          :: kill
    procedure, private :: probe
end type gpu_device

! One GPU step's hold on the library's process state, made by the step's owner before its first device and killed
! after its last: it saves the default device it found and selects the GPU, saves the cache limit at its first
! change, and at its kill, once the work in flight has completed, puts the limit back, then the device. The devices
! that change the cache limit borrow it through their factories; none ends it
type :: gpu_session
    private
    integer        :: previous_device = -1
    integer(int64) :: previous_cap    = -1_int64
    integer(int64) :: largest_free    = 0_int64
    integer(int64) :: threshold       = -1_int64
    logical        :: l_open          = .false.
    logical        :: l_cap           = .false.
  contains
    procedure :: new           => new_session
    procedure :: is_open       => session_is_open
    procedure :: set_cache_limit
    procedure :: cache_threshold
    procedure :: kill          => kill_session
end type gpu_session

! the first look of this process that found a usable GPU, and the process that made it
type(gpu_device), save :: kept_look
integer,          save :: kept_pid = -1

contains

    ! looks at the node's GPU; one thread, outside any parallel region. A process probes until a look finds the GPU
    ! usable: that look is kept, and a later one returns it without a call of the library. A forked child looks anew
    subroutine new( self )
        use simple_posix, only: c_getpid
        class(gpu_device), intent(inout) :: self
        logical :: kept
        call self%kill
        kept = .false.
        if( kept_look%exists ) kept = kept_pid == int(c_getpid())
        select type( self )
            type is( gpu_device )
                if( kept )then
                    self        = kept_look
                    self%ncalls = 0
                else
                    call self%probe
                    self%exists = .true.
                    if( self%usable )then
                        kept_look = self
                        kept_pid  = int(c_getpid())
                    endif
                endif
        end select
    end subroutine new

    ! the device as label and value pairs, in the order a log prints them
    subroutine describe( self, labels, values )
        use simple_string_utils, only: int2str, bytes2str
        class(gpu_device),         intent(in)  :: self
        type(string), allocatable, intent(out) :: labels(:), values(:)
        integer, parameter :: NMAX = 13
        type(string) :: lab(NMAX), val(NMAX)
        integer      :: n, i
        n = 0
        if( .not. self%exists )then
            call add('GPU', 'not looked at')
        else if( .not. gpu_support_built() )then
            call add('GPU support', 'no (built without MLX: USE_MLX=OFF)')
        else
            call add('GPU support', 'yes')
            call add('mlx-fortran', self%library)
            call add('MLX runtime', self%runtime)
            call add('backend',     self%backend)
            call add('devices',     int2str(self%ndevices))
            if( self%ndevices > 0 )then
                call add('name',                    known(self%name))
                call add('architecture',            known(self%architecture))
                call add('memory',                  bytes2str(self%memory_size))
                call add('largest buffer',          bytes2str(self%max_buffer_length))
                call add('recommended working set', bytes2str(self%max_working_set))
            endif
            if( self%usable )then
                if( self%kernels )then
                    call add('usable', 'yes, custom kernels included')
                else
                    call add('usable', 'yes, without custom kernels: '//self%why)
                endif
            else
                call add('usable', 'no: '//self%why)
            endif
            if( self%usable )then
                if( self%full_products )then
                    call add('matrix products', 'full float32')
                else
                    call add('matrix products', 'reduced precision (the device''s engines sum on their own)')
                endif
            endif
            if( len(self%kernel_cache) > 0 ) call add('kernel cache', self%kernel_cache)
        endif
        allocate(labels(n), values(n))
        do i = 1, n
            labels(i) = lab(i)
            values(i) = val(i)
        end do

    contains

        subroutine add( label, value )
            character(len=*), intent(in) :: label, value
            n      = n + 1
            lab(n) = label
            val(n) = value
        end subroutine add

        function known( str ) result( out )
            character(len=*), intent(in) :: str
            character(len=:), allocatable :: out
            if( len_trim(str) > 0 )then
                out = trim(str)
            else
                out = 'unknown'
            endif
        end function known

    end subroutine describe

    ! whether this process can use the GPU (it opens, takes an upload and evaluates)
    logical function is_usable( self )
        class(gpu_device), intent(in) :: self
        is_usable = self%usable
    end function is_usable

    ! whether the GPU's driver compiles and runs a custom kernel
    logical function has_kernels( self )
        class(gpu_device), intent(in) :: self
        has_kernels = self%kernels
    end function has_kernels

    ! what the look found missing; empty when nothing
    function why_not( self ) result( why )
        class(gpu_device), intent(in) :: self
        character(len=:), allocatable :: why
        why = ''
        if( allocated(self%why) ) why = self%why
    end function why_not

    ! the kernel cache for a log: its directory, 'none: ' and why no directory is in effect, or empty on a
    ! backend that keeps none
    function kernel_cache_line( self ) result( line )
        class(gpu_device), intent(in) :: self
        character(len=:), allocatable :: line
        line = ''
        if( allocated(self%kernel_cache) ) line = self%kernel_cache
    end function kernel_cache_line

    ! the memory a process may plan with on the device: the recommended working set where the device reports
    ! one (unified memory), its memory otherwise; -1 when neither is known
    integer(int64) function memory_bytes( self )
        class(gpu_device), intent(in) :: self
        memory_bytes = self%max_working_set
        if( memory_bytes <= 0 ) memory_bytes = self%memory_size
        if( memory_bytes <= 0 ) memory_bytes = -1
    end function memory_bytes

    ! the memory a layout may divide: a card's memory less what other processes, this one's waiting lanes among them,
    ! hold now (read at this call, never an earlier look's); -1 when unknown
    integer(int64) function plan_bytes( self )
        use simple_gpu_budget, only: gpu_plan_bytes
        class(gpu_device), intent(in) :: self
        integer(int64) :: peak, active, cached
        call gpu_memory_now(peak, active, cached)
        plan_bytes = gpu_plan_bytes(self%memory_bytes(), gpu_free_bytes(), max(0_int64, active) + max(0_int64, cached), &
            &self%shares_host_memory())
    end function plan_bytes

    ! the largest single buffer the device allocates (bytes); -1 unknown
    integer(int64) function largest_buffer_bytes( self )
        class(gpu_device), intent(in) :: self
        largest_buffer_bytes = self%max_buffer_length
        if( largest_buffer_bytes <= 0 ) largest_buffer_bytes = -1
    end function largest_buffer_bytes

    ! whether the device's memory is the host's (unified memory: Metal), so the two are one budget
    logical function shares_host_memory( self )
        class(gpu_device), intent(in) :: self
        shares_host_memory = .false.
        if( allocated(self%backend) ) shares_host_memory = self%backend == 'Metal'
    end function shares_host_memory

    ! the calls into the library the look made (none in a build without MLX, and none where the look is the kept one)
    integer function library_calls( self )
        class(gpu_device), intent(in) :: self
        library_calls = self%ncalls
    end function library_calls

    subroutine kill( self )
        class(gpu_device), intent(inout) :: self
        if( allocated(self%backend)      ) deallocate(self%backend)
        if( allocated(self%name)         ) deallocate(self%name)
        if( allocated(self%architecture) ) deallocate(self%architecture)
        if( allocated(self%library)      ) deallocate(self%library)
        if( allocated(self%runtime)      ) deallocate(self%runtime)
        if( allocated(self%why)          ) deallocate(self%why)
        if( allocated(self%kernel_cache) ) deallocate(self%kernel_cache)
        self%memory_size       = -1
        self%max_buffer_length = -1
        self%max_working_set   = -1
        self%ndevices          = 0
        self%ncalls            = 0
        self%usable            = .false.
        self%kernels           = .false.
        self%full_products     = .false.
        self%exists            = .false.
    end subroutine kill

    ! THE LOOK AT THE NODE: the calls into mlx-fortran

    ! whether this build has GPU support (USE_MLX)
    logical function gpu_support_built()
#ifdef USE_MLX
        gpu_support_built = .true.
#else
        gpu_support_built = .false.
#endif
    end function gpu_support_built

    ! after a part: the library's cache of freed buffers given back, then its active and cached bytes; -1 and -1
    ! without a call into the library when no GPU session opened, or stayed open, since the cache was last given back
    subroutine release_gpu_cache( active, cached )
        integer(int64), intent(out) :: active, cached
#ifdef USE_MLX
        integer :: st
#endif
        active = -1_int64
        cached = -1_int64
#ifdef USE_MLX
        if( .not. (l_looked .and. l_session_since_release) ) return
        call mlx_synchronize(status=st)
        call mlx_clear_cache()
        ! a session still open may fill the cache again: the next release gives that back
        l_session_since_release = nsessions_open > 0
        active = mlx_active_memory()
        cached = mlx_cache_memory()
#endif
    end subroutine release_gpu_cache

    ! a device's release point: the work in flight completed and the library's cache of freed buffers given back,
    ! within a step (the part's release after the step is release_gpu_cache)
    subroutine release_gpu_buffers()
#ifdef USE_MLX
        integer :: st
        if( .not. l_looked ) return
        call mlx_synchronize(status=st)
        call mlx_clear_cache()
#endif
    end subroutine release_gpu_buffers

    ! the library's peak since its last reset, active and cached bytes; -1 each without a usable GPU
    subroutine gpu_memory_now( peak, active, cached )
        integer(int64), intent(out) :: peak, active, cached
        peak   = -1_int64
        active = -1_int64
        cached = -1_int64
#ifdef USE_MLX
        if( .not. l_looked ) return
        peak   = mlx_peak_memory()
        active = mlx_active_memory()
        cached = mlx_cache_memory()
#endif
    end subroutine gpu_memory_now

    ! what is free on the device now, over all processes (a card with its own memory reports it); -1 where the device
    ! does not say or this process has no usable GPU
    integer(int64) function gpu_free_bytes()
        gpu_free_bytes = -1_int64
#ifdef USE_MLX
        if( .not. l_looked ) return
        gpu_free_bytes = mlx_device_info_size(MLX_DEVICES%gpu, 'free_memory')
#endif
    end function gpu_free_bytes

    ! the bytes of this process's footprint that are the library's buffers, in use and cached: none where the GPU has
    ! its own memory or is unavailable. A demand that charges the device's terms leaves them out of what is held
    integer(int64) function gpu_bytes_in_footprint()
#ifdef USE_MLX
        integer(int64) :: peak, active, cached
#endif
        gpu_bytes_in_footprint = 0_int64
#ifdef USE_MLX
        if( .not. l_shares_host ) return
        call gpu_memory_now(peak, active, cached)
        gpu_bytes_in_footprint = max(0_int64, active) + max(0_int64, cached)
#endif
    end function gpu_bytes_in_footprint

    ! THE SESSION OF A GPU STEP

    ! the GPU selected after the default device in effect is saved; status 0, or message says why not
    subroutine new_session( self, status, message )
        class(gpu_session),            intent(inout) :: self
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
#ifdef USE_MLX
        integer :: st
#endif
        call self%kill
        status  = 1
        message = 'built without MLX'
#ifdef USE_MLX
        message = 'no successful GPU probe before the session'
        if( .not. l_looked ) return
        self%previous_device = mlx_default_device()
        call mlx_set_default_device(MLX_DEVICES%gpu, status=status)
        if( status /= 0 )then
            message = 'the GPU cannot be selected: '//mlx_last_error()
            call mlx_set_default_device(self%previous_device, status=st)
            self%previous_device = -1
            return
        endif
        message = ''
        self%l_open = .true.
        nsessions_open          = nsessions_open + 1
        l_session_since_release = .true.
#endif
    end subroutine new_session

    logical function session_is_open( self )
        class(gpu_session), intent(in) :: self
        session_is_open = self%l_open
    end function session_is_open

    ! Overlapping devices share one cache. Keep the largest possible free until all have
    ! finished. Lowering the MLX threshold alone leaves previously cached bytes in place.
    subroutine set_cache_limit( self, bytes, buffer, traffic )
        use simple_gpu_traffic, only: gpu_traffic
        use simple_gpu_budget,  only: gpu_cache_threshold
        class(gpu_session), intent(inout) :: self
        integer(int64),     intent(in)    :: bytes, buffer
        type(gpu_traffic),  intent(inout) :: traffic
        if( .not. self%l_open ) return
        self%largest_free = max(self%largest_free,buffer)
        self%threshold = gpu_cache_threshold(bytes,self%largest_free)
#ifdef USE_MLX
        if( self%l_cap )then
            call mlx_set_cache_limit(self%threshold)
        else
            call mlx_set_cache_limit(self%threshold, previous=self%previous_cap)
            self%l_cap = .true.
        endif
        call traffic%called(2)
        if( mlx_cache_memory() > bytes )then
            call mlx_clear_cache()
            call traffic%called(1)
        endif
#endif
    end subroutine set_cache_limit

    integer(int64) function cache_threshold( self )
        class(gpu_session), intent(in) :: self
        cache_threshold = self%threshold
    end function cache_threshold

    ! after the step's work has completed: the cache limit put back, then the default device; idempotent
    subroutine kill_session( self )
        class(gpu_session), intent(inout) :: self
#ifdef USE_MLX
        integer :: st
#endif
        if( .not. self%l_open ) return
#ifdef USE_MLX
        call mlx_synchronize(status=st)
        if( self%l_cap ) call mlx_set_cache_limit(self%previous_cap)
        if( self%previous_device >= 0 ) call mlx_set_default_device(self%previous_device, status=st)
        nsessions_open = max(0, nsessions_open - 1)
#endif
        self%previous_device = -1
        self%previous_cap    = -1_int64
        self%largest_free    = 0_int64
        self%threshold       = -1_int64
        self%l_cap           = .false.
        self%l_open          = .false.
    end subroutine kill_session

    ! the library's process state a GPU step finds and must leave: whether the default device is the GPU, and the
    ! cache limit (read by setting it and putting it back); .false. and -1 without a call when the process never looked
    subroutine gpu_library_state( on_gpu, cache_limit )
        logical,        intent(out) :: on_gpu
        integer(int64), intent(out) :: cache_limit
#ifdef USE_MLX
        integer(int64) :: read_back
#endif
        on_gpu      = .false.
        cache_limit = -1_int64
#ifdef USE_MLX
        if( .not. l_looked ) return
        on_gpu = mlx_default_device() == MLX_DEVICES%gpu
        call mlx_set_cache_limit(0_int64, previous=cache_limit)
        call mlx_set_cache_limit(cache_limit, previous=read_back)
#endif
    end subroutine gpu_library_state

    ! a process's state before a GPU step (the default device the GPU or the CPU, the cache limit), as a job before
    ! it may have left it; no call when the process never looked
    subroutine set_gpu_library_state( on_gpu, cache_limit )
        logical,        intent(in) :: on_gpu
        integer(int64), intent(in) :: cache_limit
#ifdef USE_MLX
        integer :: st
        if( .not. l_looked ) return
        call mlx_set_default_device(merge(MLX_DEVICES%gpu, MLX_DEVICES%cpu, on_gpu), status=st)
        call mlx_set_cache_limit(cache_limit)
#else
        if( on_gpu .and. cache_limit < 0_int64 ) return
#endif
    end subroutine set_gpu_library_state

    ! fills the device from the library's inquiries and the usability check
    subroutine probe( self )
        class(gpu_device), intent(inout) :: self
#ifdef USE_MLX
        integer :: gpu
        gpu = MLX_DEVICES%gpu
        ! before any other call: the library takes the directory only while it is unused in the process
        self%kernel_cache = kernel_cache_named()
        self%library = mlxf_build_description()
        self%runtime = mlxf_runtime_description()
        if( mlx_metal_is_available() )then
            self%backend = 'Metal'
        else if( mlx_cuda_is_available() )then
            self%backend = 'CUDA'
        else
            self%backend = 'CPU only'
        endif
        self%ndevices     = mlx_device_count(gpu)
        self%name         = ''
        self%architecture = ''
        if( self%ndevices > 0 )then
            self%name              = mlx_device_info_string(gpu, 'device_name')
            self%architecture      = mlx_device_info_string(gpu, 'architecture')
            ! Metal reports memory_size, a CUDA card total_memory
            self%memory_size       = mlx_device_info_size(gpu, 'memory_size')
            if( self%memory_size <= 0 ) self%memory_size = mlx_device_info_size(gpu, 'total_memory')
            self%max_buffer_length = mlx_device_info_size(gpu, 'max_buffer_length')
            self%max_working_set   = mlx_device_info_size(gpu, 'max_recommended_working_set_size')
        endif
        call gpu_usable(self%usable, self%kernels, self%full_products, self%why)
        ! A failed probe still counts, but even reading memory counters can open the missing device.
        self%ncalls = 1
        l_looked    = self%usable
        l_shares_host = self%shares_host_memory()
#else
        self%backend      = 'none'
        self%name         = ''
        self%architecture = ''
        self%library      = ''
        self%runtime      = ''
        self%kernel_cache = ''
        self%why          = 'built without MLX'
#endif
    end subroutine probe

#ifdef USE_MLX
    ! names <installation>/mlx_kernels (the environment's SIMPLE_PATH when absolute, else the one compiled in) to the
    ! library as the directory of its cache of compiled kernels. Returns the directory in effect (one MLX's own variable
    ! names is kept), 'none: ' and why none is, or nothing on a backend without a cache
    function kernel_cache_named() result( cache )
        use simple_defs,   only: SIMPLE_PATH
        use simple_syslib, only: simple_getenv
        character(len=*), parameter   :: SUBDIR = 'mlx_kernels'
        character(len=:), allocatable :: cache
        type(string) :: root
        integer      :: st
        ! a directory in effect is the environment's or an earlier look's: the library takes none after its first use
        cache = mlx_kernel_cache_dir()
        if( len(cache) > 0 ) return
        root = simple_getenv('SIMPLE_PATH', st, silent=.true.)
        if( st /= 0 .or. index(root%to_char(), '/') /= 1 ) root = SIMPLE_PATH
        call mlx_set_kernel_cache_dir(root%to_char()//'/'//SUBDIR, st)
        if( st == 0 )then
            cache = mlx_kernel_cache_dir()
        else if( mlx_last_error_class() == MLX_ERROR_CLASSES%argument )then
            ! the path is absolute, so the call itself is refused: the library is in use and no directory in effect
            cache = 'none: an earlier look at the GPU in this process took no directory (prg=info_machine says why)'
        else
            cache = 'none: '//mlx_last_error()
        endif
    end function kernel_cache_named

    ! whether this process can use the GPU, whether its driver compiles and runs a custom kernel, and whether the
    ! library's matrix products are full float32 there (a line of the description: SIMPLE's engines use their own);
    ! why says what failed. The default device is left as it was
    subroutine gpu_usable( usable, kernels, products, why )
        logical,                       intent(out) :: usable, kernels, products
        character(len=:), allocatable, intent(out) :: why
        type(mlx_array), allocatable :: outs(:)
        type(mlx_custom_kernel_spec) :: spec
        type(mlx_custom_kernel)      :: k
        type(mlx_array)              :: m, c
        real(real32)                 :: h(2,2), r(2,2), hh(2,2)
        integer                      :: st, previous
        usable   = .false.
        kernels  = .false.
        products = .false.
        why      = ''
        ! without a GPU device a Metal or CUDA build of MLX cannot allocate at all, so this is asked first
        if( mlx_device_count(MLX_DEVICES%gpu) <= 0 )then
            why = 'no GPU device opens in this session'
            return
        endif
        previous = mlx_default_device()
        call mlx_set_default_device(MLX_DEVICES%gpu, status=st)
        if( st /= 0 )then
            why = 'the GPU cannot be selected: '//mlx_last_error()
            return
        endif
        ! a product that is exact in float32 and not in a shorter mantissa
        h = reshape([2049., 1., 1., 1.], [2,2])
        call mlx_from_checked(h, m, st)
        if( st == 0 )then
            c = matmul(m, m)
            call mlx_to(r, c, status=st)
        endif
        if( st /= 0 )then
            why = 'the GPU cannot allocate or evaluate: '//mlx_last_error()
        else
            ! a reduced mantissa is within a thousandth of the product; anything further is a wrong answer
            hh = matmul(h, h)
            if( .not. all(abs(r - hh) <= 1.e-2 * abs(hh)) ) why = 'the GPU evaluates a small product wrongly'
        endif
        if( len(why) > 0 )then
            call release
            call mlx_set_default_device(previous, status=st)
            return
        endif
        products = all(r == hh)
        usable   = .true.
        ! one thread an element: out = inp + 1; the source is compiled at the first evaluation
        spec%name          = 'simple_gpu_usable_probe'
        spec%input_names   = ['inp']
        spec%output_names  = ['out']
        spec%source        = 'uint elem = thread_position_in_grid.x;'//new_line('a')//'out[elem] = inp[elem] + 1.0f;'
        spec%cuda_source   = 'int elem = blockIdx.x * blockDim.x + threadIdx.x;'//new_line('a')// &
                             'if (elem >= 4) return;'//new_line('a')//'out[elem] = inp[elem] + 1.0f;'
        spec%grid          = [4, 1, 1]
        spec%threadgroup   = [4, 1, 1]
        spec%output_shapes = [2, 2]
        call k%new(spec, status=st)
        if( st == 0 ) call k%apply([m], outs, status=st)
        if( st == 0 ) call mlx_to(r, outs(1), status=st)
        if( st /= 0 )then
            why = 'the GPU does not compile or run a custom kernel: '//mlx_last_error()
        else if( .not. all(abs(r - (h + 1.)) <= 1.e-6) )then
            why = 'the GPU runs a custom kernel wrongly'
        else
            kernels = .true.
        endif
        call release
        call mlx_set_default_device(previous, status=st)

    contains

        ! the probe's handles, so that nothing of it stays on the device
        subroutine release
            integer :: i
            call m%kill()
            call c%kill()
            if( allocated(outs) )then
                do i = 1, size(outs)
                    call outs(i)%kill()
                end do
                deallocate(outs)
            endif
            call k%kill()
        end subroutine release

    end subroutine gpu_usable
#endif

end module simple_gpu_device
