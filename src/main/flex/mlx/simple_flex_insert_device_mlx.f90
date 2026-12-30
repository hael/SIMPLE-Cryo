!@descr: Ordered gather of FLEX Gram and complex right-hand-side channels into the two packed half systems
module simple_flex_insert_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real64
use omp_lib,                       only: omp_get_wtime
use mlxf,                          only: mlx_array, mlx_custom_kernel, mlx_custom_kernel_spec, mlx_from, mlx_to, mlx_eval, mlx_zeros, mlx_cumsum, &
    &mlx_last_error, mlx_default_device, mlx_peak_memory, mlx_active_memory, mlx_cache_memory, MLX_DTYPES, MLX_DEVICES
use simple_gpu_kernel_text,        only: GPU_KERNEL_PLAIN
use simple_gpu_array_mlx,          only: held_array
use simple_gpu_kb_window,          only: kb_window_fit, GPU_KB_TAP
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_POSES, GPU_SENT_PLANES, GPU_SENT_VARIATES, GPU_FETCHED_ACCUMS
use simple_flex_insert_device,     only: flex_insert_device, flex_insert_source, flex_insert_tile, flex_insert_fit, &
    &FLEX_INSERT_SAMPLES
use simple_error,                  only: simple_exception
implicit none
private
#include "simple_local_flags.inc"

public :: flex_insert_device_mlx

character(len=1), parameter :: NL = achar(10)
! Channels are contiguous within a voxel. Each thread carries the running sum
! across the entire list, with the previous tile as its initial value.
character(len=*), parameter :: INSERT_SRC = &
    &'const int i = int(thread_position_in_grid.x);'//NL// &
    &'if (i >= dims[0]) return;'//NL// &
    &'const int width = dims[1], np = dims[2], slot = i / width, ch = i % width;'//NL// &
    &'float sum = acc[i];'//NL// &
    &'for (int t = offsets[slot]; t < offsets[slot+1]; ++t) {'//NL// &
    &'  const int addr = int(taps[2*t]);'//NL// &
    &'  const int p = 4*(addr < 0 ? -addr-1 : addr);'//NL// &
    &'  const float w = taps[2*t+1], scale = scales[width*int(samples[p])+ch];'//NL// &
    &'  if (ch < np) sum += (w*samples[p+1])*scale;'//NL// &
    &'  else {'//NL// &
    &'    const int im = (ch-np)&1;'//NL// &
    &'    sum += (addr < 0 && im ? -w : w)*(samples[p+2+im]*scale);'//NL// &
    &'  }'//NL// &
    &'}'//NL// &
    &'out[i] = sum;'//NL

! The list of every slot: the samples whose window holds its lattice point, by plane, h and k, the even half's
! slots first. A point stands for its images one period away too. One text counts and, given the counts' prefix
! sum, fills, so that both passes take the same samples. A sample beyond the origin is its mate's conjugate, a
! negative address. dims: points of a half, planes of the even half, of both, pitch, period, squared reach, fill
character(len=*), parameter :: LIST_SRC = &
    &'const int i = int(thread_position_in_grid.x), np = dims[0];'//NL// &
    &'const bool fill = dims[6] != 0;'//NL// &
    &'if (i > 2*np || (fill && i == 2*np)) return;'//NL// &
    &'if (i == 2*np) { counts[i] = 0; return; }'//NL// &
    &'const int odd = i / np, at = 3*(i % np), N = dims[4];'//NL// &
    &'const int p0 = odd ? dims[1] : 0, p1 = odd ? dims[2] : dims[1];'//NL// &
    &'float X[8], Y[8], Z[8];'//NL// &
    &'int images = 0;'//NL// &
    &'for (int c = -1; c <= 1; ++c) for (int b = -1; b <= 1; ++b) for (int a = -1; a <= 1; ++a) {'//NL// &
    &'  const int x = points[at] + a*N, y = points[at+1] + b*N, z = points[at+2] + c*N;'//NL// &
    &'  if (x*x + y*y + z*z > dims[5] || images == 8) continue;'//NL// &
    &'  X[images] = float(x); Y[images] = float(y); Z[images] = float(z);'//NL// &
    &'  ++images;'//NL// &
    &'}'//NL// &
    &'int n = fill ? offsets[i] : 0;'//NL// &
    &'const int stop = fill ? offsets[i+1] : 0;'//NL// &
    &'for (int p = p0; p < p1; ++p) {'//NL// &
    &'  const device float* A = axes + 12*p;'//NL// &
    &'  const device int* D = disks + 8*p;'//NL// &
    &'  for (int m = 0; m < images; ++m) {'//NL// &
    &'    const float vx = X[m], vy = Y[m], vz = Z[m];'//NL// &
    &'    if (K_ABS(vx*A[8] + vy*A[9] + vz*A[10]) > 1.501f*A[11]) continue;'//NL// &
    &'    const float hc = 0.5f*(vx*A[0] + vy*A[1] + vz*A[2]), hw = 0.751f*A[3];'//NL// &
    &'    const float kc = 0.5f*(vx*A[4] + vy*A[5] + vz*A[6]), kw = 0.751f*A[7];'//NL// &
    &'    const int h0 = max(int(K_CEIL(hc - hw)), D[2]), h1 = min(int(K_FLOOR(hc + hw)), D[3]);'//NL// &
    &'    const int k0 = max(int(K_CEIL(kc - kw)), D[4]), k1 = min(int(K_FLOOR(kc + kw)), D[5]);'//NL// &
    &'    for (int h = h0; h <= h1; ++h) for (int k = k0; k <= k1; ++k) {'//NL// &
    &'      if (h*h + k*k > D[1]) continue;'//NL// &
    &'      const float lx = 2.0f*(float(h)*A[0] + float(k)*A[4]);'//NL// &
    &'      const float ly = 2.0f*(float(h)*A[1] + float(k)*A[5]);'//NL// &
    &'      const float lz = 2.0f*(float(h)*A[2] + float(k)*A[6]);'//NL// &
    &'      const float ix = K_ROUND(lx), iy = K_ROUND(ly), iz = K_ROUND(lz);'//NL// &
    &'      const float jx = vx - ix, jy = vy - iy, jz = vz - iz;'//NL// &
    &'      if (K_ABS(jx) > 1.5f || K_ABS(jy) > 1.5f || K_ABS(jz) > 1.5f) continue;'//NL// &
    &'      if (fill && n < stop) {'//NL// &
    &'        const int q = k > 0 ? D[0] - h - dims[3]*k : D[0] + h + dims[3]*k;'//NL// &
    &'        taps[2*n] = float(k > 0 ? -q-1 : q);'//NL// &
    &'        taps[2*n+1] = kb_tap(w3, jx, lx - ix)*kb_tap(w3, jy, ly - iy)*kb_tap(w3, jz, lz - iz);'//NL// &
    &'      }'//NL// &
    &'      ++n;'//NL// &
    &'    }'//NL// &
    &'  }'//NL// &
    &'}'//NL// &
    &'if (!fill) counts[i] = n;'//NL

type, extends(flex_insert_device) :: flex_insert_device_mlx
    private
    type(gpu_budget),  pointer     :: budget  => null()
    type(gpu_traffic), pointer     :: traffic => null()
    type(mlx_array)                :: sums
    type(mlx_array)                :: lattice, window
    type(mlx_custom_kernel)        :: kernel, counter, filler
    integer,           allocatable :: points(:,:) ! (3,slots of a half) lattice point of every packed slot
    integer                        :: period = 0, reach = 0
    integer                        :: width  = 0, slots = 0
  contains
    procedure          :: new
    procedure          :: place
    procedure          :: add
    procedure          :: fetch
    procedure          :: kill
    procedure, private :: open_lists
    procedure, private :: find_lists
end type flex_insert_device_mlx

contains

    subroutine new( self, budget, traffic, status, message )
        class(flex_insert_device_mlx),  intent(inout) :: self
        type(gpu_budget),  target,      intent(inout) :: budget
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        call self%kill
        call traffic%called(1)
        status = 1
        message = 'FLEX insertion requires a GPU session'
        if( mlx_default_device() /= MLX_DEVICES%gpu ) return
        self%budget => budget
        self%traffic => traffic
        self%room = budget%room_bytes()
        self%gathers = .true.
        status = 0
        message = ''
    end subroutine new

    subroutine place( self, points, period, reach )
        class(flex_insert_device_mlx), intent(inout) :: self
        integer,                       intent(in)    :: points(:,:), period, reach
        self%points = points
        self%period = period
        self%reach  = reach
        self%placed = .true.
    end subroutine place

    subroutine add( self, tile )
        class(flex_insert_device_mlx), intent(inout) :: self
        type(flex_insert_tile),        intent(in)    :: tile
        type(mlx_custom_kernel_spec) :: s
        type(mlx_array), allocatable :: result(:)
        type(mlx_array) :: offsets, taps, samples, scales, dims
        integer         :: st, width, slots
        integer(int64)  :: need
        logical         :: fits
        real(real64)    :: start
        width = size(tile%scales,1)
        slots = self%slots
        if( self%width == 0 )then
            if( .not. self%placed ) THROW_HARD('missing FLEX lattice points')
            slots = 2*size(self%points,2)
        endif
        call flex_insert_fit(width,slots,FLEX_INSERT_SAMPLES,27*FLEX_INSERT_SAMPLES,size(tile%scales,2), &
            &self%room,self%budget%largest_buffer(),fits,need)
        self%peak_bound = max(self%peak_bound,need)
        if( .not. fits ) THROW_HARD('FLEX insertion exceeds admitted room, buffer or index limit')
        if( self%width == 0 )then
            self%width = width
            self%slots = slots
            self%sums = mlx_zeros([width,slots])
            s = mlx_custom_kernel_spec()
            s%name = 'simple_flex_insert'
            s%source = INSERT_SRC
            s%cuda_source = INSERT_SRC
            s%header = GPU_KERNEL_PLAIN
            s%input_names = [character(len=7) :: 'acc', 'offsets', 'taps', 'samples', 'scales', 'dims']
            s%output_names = [character(len=3) :: 'out']
            s%grid = [256*((width*slots+255)/256),1,1]
            s%threadgroup = [256,1,1]
            s%output_shapes = [width,slots]
            s%output_ranks = [2]
            s%output_dtypes = [MLX_DTYPES%float32]
            call self%kernel%new(s,status=st)
            if( st /= 0 ) THROW_HARD('FLEX insertion kernel: '//mlx_last_error())
            call self%traffic%called(2)
            call self%open_lists
        endif
        if( width /= self%width ) THROW_HARD('FLEX insertion changed lattice within iteration')
        call self%find_lists(tile,offsets,taps)
        if( allocated(self%residual) )then
            call held_array(self%residual,samples,fits)
            if( .not.fits ) THROW_HARD('missing FLEX residual array')
        else
            samples = mlx_from(tile%samples)
            call self%traffic%add_sent(GPU_SENT_PLANES,4_int64*size(tile%samples))
        endif
        scales = mlx_from(tile%scales)
        dims = mlx_from([width*slots,width,tile%npairs])
        call self%traffic%add_sent(GPU_SENT_POSES,12_int64)
        call self%traffic%add_sent(GPU_SENT_VARIATES,4_int64*size(tile%scales))
        call self%kernel%apply([self%sums,offsets,taps,samples,scales,dims],result,st)
        if( st /= 0 ) THROW_HARD('FLEX gather: '//mlx_last_error())
        start = omp_get_wtime()
        call mlx_eval([result(1)],status=st)
        if( st /= 0 ) THROW_HARD('FLEX gather evaluation: '//mlx_last_error())
        call self%traffic%add_wait(omp_get_wtime()-start)
        call self%traffic%called(merge(4,5,allocated(self%residual)))
        call self%traffic%note_memory(mlx_peak_memory(),mlx_active_memory(),cache=mlx_cache_memory())
        call self%sums%kill()
        self%sums = result(1)
        call result(1)%kill()
        call offsets%kill()
        call taps%kill()
        call samples%kill()
        call scales%kill()
        call dims%kill()
    end subroutine add

    ! The lattice of an iteration on the card: its points, the window and the two passes of the list's kernel
    subroutine open_lists( self )
        class(flex_insert_device_mlx), intent(inout) :: self
        type(mlx_custom_kernel_spec) :: s
        real                         :: w3(16)
        integer                      :: st
        call kb_window_fit(w3)
        self%window = mlx_from(w3)
        self%lattice = mlx_from(self%points)
        call self%traffic%add_sent(GPU_SENT_POSES,4_int64*(size(self%points)+size(w3)))
        s = mlx_custom_kernel_spec()
        s%name = 'simple_flex_lists'
        s%source = LIST_SRC
        s%cuda_source = LIST_SRC
        s%header = GPU_KERNEL_PLAIN//GPU_KB_TAP
        s%input_names = [character(len=7) :: 'points', 'axes', 'disks', 'w3', 'offsets', 'dims']
        s%output_names = [character(len=6) :: 'counts', 'taps']
        s%grid = [256*((self%slots+256)/256),1,1]
        s%threadgroup = [256,1,1]
        s%output_ranks = [1,2]
        s%output_dtypes = [MLX_DTYPES%int32,MLX_DTYPES%float32]
        s%output_shapes = [self%slots+1, 2,4]
        call self%counter%new(s,status=st)
        if( st /= 0 ) THROW_HARD('FLEX counting kernel: '//mlx_last_error())
        s%output_shapes = [8, 2,27*FLEX_INSERT_SAMPLES]
        call self%filler%new(s,status=st)
        if( st /= 0 ) THROW_HARD('FLEX list kernel: '//mlx_last_error())
        call self%traffic%called(4)
    end subroutine open_lists

    ! The tile's lists on the card, unevaluated: count, prefix sum, fill
    subroutine find_lists( self, tile, offsets, taps )
        class(flex_insert_device_mlx), intent(inout) :: self
        type(flex_insert_tile),        intent(in)    :: tile
        type(mlx_array),               intent(out)   :: offsets, taps
        type(mlx_array), allocatable :: found(:)
        type(mlx_array) :: axes, disks, dims, none
        integer         :: st, d(8)
        axes = mlx_from(tile%axes)
        disks = mlx_from(tile%disks)
        d = [size(self%points,2),tile%nplanes(1),sum(tile%nplanes),tile%pitch,self%period,self%reach,0,0]
        dims = mlx_from(d)
        none = mlx_from(spread(0,1,8))
        call self%counter%apply([self%lattice,axes,disks,self%window,none,dims],found,st)
        if( st /= 0 ) THROW_HARD('FLEX sample counts: '//mlx_last_error())
        offsets = mlx_cumsum(found(1),inclusive=.false.)
        d(7) = 1
        dims = mlx_from(d)
        call found(1)%kill()
        call found(2)%kill()
        call self%filler%apply([self%lattice,axes,disks,self%window,offsets,dims],found,st)
        if( st /= 0 ) THROW_HARD('FLEX sample lists: '//mlx_last_error())
        taps = found(2)
        call self%traffic%called(8)
        call self%traffic%add_sent(GPU_SENT_POSES,4_int64*(size(tile%axes)+size(tile%disks)+24))
        call found(1)%kill()
        call found(2)%kill()
        call axes%kill()
        call disks%kill()
        call dims%kill()
        call none%kill()
    end subroutine find_lists

    subroutine fetch( self, source )
        class(flex_insert_device_mlx), intent(inout) :: self
        class(flex_insert_source),     intent(inout) :: source
        real, allocatable :: packed(:,:)
        integer      :: np, nc, n, st
        real(real64) :: start
        if( self%width == 0 ) return
        np = size(source%gram_e,1)
        nc = size(source%rhs_e,1)
        n = size(source%gram_e,2)
        if( self%slots /= 2*n .or. self%width /= np+2*nc ) THROW_HARD('FLEX packed output shape changed')
        allocate(packed(self%width,self%slots))
        start = omp_get_wtime()
        call mlx_to(packed,self%sums,status=st)
        if( st /= 0 ) THROW_HARD('FLEX packed sums: '//mlx_last_error())
        call self%traffic%add_copies(omp_get_wtime()-start)
        call self%traffic%called(1)
        call self%traffic%add_fetched(GPU_FETCHED_ACCUMS,4_int64*size(packed,kind=int64))
        call source%add_packed(packed)
        call drop(self)
    end subroutine fetch

    subroutine drop( self )
        class(flex_insert_device_mlx), intent(inout) :: self
        call self%kernel%kill()
        call self%counter%kill()
        call self%filler%kill()
        call self%sums%kill()
        call self%lattice%kill()
        call self%window%kill()
        if( allocated(self%points) ) deallocate(self%points)
        self%placed = .false.
        self%width = 0
        self%slots = 0
    end subroutine drop

    subroutine kill( self )
        class(flex_insert_device_mlx), intent(inout) :: self
        call drop(self)
        call self%end_batch
        nullify(self%budget,self%traffic)
        self%peak_bound = 0_int64
        self%room = 0_int64
    end subroutine kill
end module simple_flex_insert_device_mlx
