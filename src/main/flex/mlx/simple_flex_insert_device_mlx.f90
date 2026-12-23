!@descr: Ordered gather of FLEX Gram and complex right-hand-side channels into the two packed half systems
module simple_flex_insert_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real64
use omp_lib,                       only: omp_get_wtime
use mlxf,                          only: mlx_array, mlx_custom_kernel, mlx_custom_kernel_spec, mlx_from, mlx_to, mlx_eval, mlx_zeros, &
    &mlx_last_error, mlx_default_device, mlx_peak_memory, mlx_active_memory, mlx_cache_memory, MLX_DTYPES, MLX_DEVICES
use simple_gpu_kernel_text,        only: GPU_KERNEL_PLAIN
use simple_gpu_array_mlx,          only: held_array
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_POSES, GPU_SENT_PLANES, GPU_SENT_VARIATES, GPU_FETCHED_ACCUMS
use simple_flex_insert_device,     only: flex_insert_device, flex_insert_source, flex_insert_tile, flex_insert_fit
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

type, extends(flex_insert_device) :: flex_insert_device_mlx
    private
    type(gpu_budget),  pointer :: budget  => null()
    type(gpu_traffic), pointer :: traffic => null()
    type(mlx_array)            :: sums
    type(mlx_custom_kernel)    :: kernel
    integer                    :: width = 0, slots = 0
  contains
    procedure :: new
    procedure :: add
    procedure :: fetch
    procedure :: kill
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
        status = 0
        message = ''
    end subroutine new

    subroutine add( self, tile )
        class(flex_insert_device_mlx), intent(inout) :: self
        type(flex_insert_tile),        intent(in)    :: tile
        type(mlx_custom_kernel_spec) :: s
        type(mlx_array), allocatable :: result(:)
        type(mlx_array) :: offsets, taps, samples, scales, dims
        integer         :: st, width, slots, n
        integer(int64)  :: need
        logical         :: fits
        real(real64)    :: start
        width = size(tile%scales,1)
        slots = size(tile%offsets)-1
        call flex_insert_fit(width,slots,size(tile%samples,2),size(tile%taps,2),size(tile%scales,2), &
            &self%room,self%budget%largest_buffer(),fits,need)
        self%peak_bound = max(self%peak_bound,need)
        if( .not. fits ) THROW_HARD('FLEX insertion exceeds admitted room, buffer or index limit')
        n = width*slots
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
            s%grid = [256*((n+255)/256),1,1]
            s%threadgroup = [256,1,1]
            s%output_shapes = [width,slots]
            s%output_ranks = [2]
            s%output_dtypes = [MLX_DTYPES%float32]
            call self%kernel%new(s,status=st)
            if( st /= 0 ) THROW_HARD('FLEX insertion kernel: '//mlx_last_error())
            call self%traffic%called(2)
        endif
        if( width /= self%width .or. slots /= self%slots ) THROW_HARD('FLEX insertion changed lattice within iteration')
        offsets = mlx_from(tile%offsets)
        taps = mlx_from(tile%taps)
        if( allocated(self%residual) )then
            call held_array(self%residual,samples,fits)
            if( .not.fits ) THROW_HARD('missing FLEX residual array')
        else
            samples = mlx_from(tile%samples)
            call self%traffic%add_sent(GPU_SENT_PLANES,4_int64*size(tile%samples))
        endif
        scales = mlx_from(tile%scales)
        dims = mlx_from([n,width,tile%npairs])
        call self%traffic%add_sent(GPU_SENT_POSES,4_int64*(size(tile%offsets)+size(tile%taps)+3))
        call self%traffic%add_sent(GPU_SENT_VARIATES,4_int64*size(tile%scales))
        call self%kernel%apply([self%sums,offsets,taps,samples,scales,dims],result,st)
        if( st /= 0 ) THROW_HARD('FLEX gather: '//mlx_last_error())
        start = omp_get_wtime()
        call mlx_eval([result(1)],status=st)
        if( st /= 0 ) THROW_HARD('FLEX gather evaluation: '//mlx_last_error())
        call self%traffic%add_wait(omp_get_wtime()-start)
        call self%traffic%called(merge(6,7,allocated(self%residual)))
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
        call self%sums%kill()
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
