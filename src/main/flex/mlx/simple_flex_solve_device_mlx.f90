!@descr: Resident zero-start coupled FLEX solver with batched transforms of the three spatial axes
module simple_flex_solve_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real64
use omp_lib,                       only: omp_get_wtime
use simple_flex_solve_device,      only: flex_solve_device, flex_solve_system, pcg_workspace, pcg_step_norms, flex_solve_fit, solve_lap
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_VOLUMES, GPU_FETCHED_VOLUMES, GPU_FETCHED_SOLVE_SUMS
use simple_gpu_kernel_text,        only: GPU_KERNEL_PLAIN
use simple_error,                  only: simple_exception
use mlxf,                          only: mlx_array, mlx_custom_kernel, mlx_custom_kernel_spec, mlx_from, mlx_to, mlx_eval, mlx_zeros_like, &
    &mlx_pad, mlx_take, mlx_slice, mlx_permute, mlx_concatenate, mlx_fftshift, mlx_rfftn, mlx_irfftn, &
    &mlx_default_device, MLX_DEVICES, MLX_DTYPES, MLX_FFT_NORMS, mlx_last_error, mlx_peak_memory, mlx_active_memory, &
    &mlx_cache_memory, mlx_reset_peak_memory, sum, reshape, real, aimag, cmplx, abs, merge
implicit none
private
#include "simple_local_flags.inc"
public :: flex_solve_device_mlx, test_solve_action

integer,          parameter :: XYZ(3) = [1,2,3]
character(len=1), parameter :: NL     = achar(10)
! One thread owns one voxel of one output component. The Gram is dense and
! voxel-leading. The inverse is pair-leading and zero outside its measured slots.
character(len=*), parameter :: COUPLE_SRC = &
    &'const int i = int(thread_position_in_grid.x);'//NL// &
    &'const int nv = dims[0], k = dims[1];'//NL// &
    &'if (i >= nv*k) return;'//NL// &
    &'const int v = i%nv, q = i/nv, slot = slots[v]-2;'//NL// &
    &'float a = 0.0f, b = 0.0f;'//NL// &
    &'if (!dims[2] || slot >= 0) {'//NL// &
    &'  for (int j = 0; j < k; ++j) {'//NL// &
    &'    const int p = pairs[q+j*k]-1;'//NL// &
    &'    const float c = weights[dims[2] ? slot*dims[3]+p : p*nv+v];'//NL// &
    &'    a += c*xr[j*nv+v]; b += c*xi[j*nv+v];'//NL// &
    &'  }'//NL// &
    &'}'//NL// &
    &'yr[i] = a; yi[i] = b;'//NL

type, extends(pcg_workspace) :: coupled_workspace
    integer                               :: n, m, k
    integer                               :: group ! components a transform batch takes at a time
    type(gpu_traffic),    pointer         :: traffic => null()
    procedure(solve_lap), pointer, nopass :: lap     => null()
    type(mlx_array)                       :: slots, pairs, gram_dims, inv_dims, gram, inverse, support, outside, ridge, lambda
    type(mlx_array)                       :: b, x, r, p, hp, z
    type(mlx_custom_kernel)               :: couple
    logical                               :: has_ridge
    real(real64)                          :: bb
  contains
    procedure, private :: apply, fetch, sent, nbatches, batch
    procedure :: norms
    procedure :: residual
    procedure :: zero_start
    procedure :: rescale
    procedure :: precondition
    procedure :: first_direction
    procedure :: direction
    procedure :: curvature
    procedure :: advance
end type coupled_workspace

type, extends(flex_solve_device) :: flex_solve_device_mlx
    private
    type(gpu_budget),  pointer             :: budget      => null()
    type(gpu_traffic), pointer             :: traffic     => null()
    real,              contiguous, pointer :: solution(:) => null()
  contains
    procedure :: new
    procedure :: load
    procedure :: finish
    procedure :: kill
end type flex_solve_device_mlx

interface
    module subroutine test_solve_action( work, probe, response, pre, gram, folded )
        class(pcg_workspace),       intent(inout) :: work
        real, contiguous,           intent(in)    :: probe(:,:,:,:)
        real, contiguous,           intent(out)   :: response(:,:,:,:)
        real, contiguous, optional, intent(out)   :: pre(:,:,:,:), gram(:,:,:,:), folded(:,:,:,:)
    end subroutine test_solve_action
end interface

contains

    subroutine new( self, budget, traffic, status, message )
        class(flex_solve_device_mlx),   intent(inout) :: self
        type(gpu_budget),  target,      intent(inout) :: budget
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        call self%kill
        call traffic%called(1)
        status = 1
        message = 'FLEX solve requires a GPU session'
        if( mlx_default_device() /= MLX_DEVICES%gpu ) return
        self%budget => budget
        self%traffic => traffic
        call mlx_reset_peak_memory()
        self%resident = .true.
        status = 0
        message = ''
    end subroutine new

    subroutine load( self, system )
        class(flex_solve_device_mlx), intent(inout) :: self
        class(flex_solve_system),     intent(in)    :: system
        integer        :: n, k
        integer(int64) :: need, room
        logical        :: fits
        n = size(system%crop,1)
        k = size(system%lambda)
        room = self%budget%room_bytes()
        if( self%room >= 0 ) room = self%room
        call flex_solve_fit(n,k,size(system%rhs,2),room,self%budget%largest_buffer(),fits,need,group=self%group)
        if( .not.fits ) THROW_HARD('FLEX solve exceeds admitted room, buffer or index limit')
        self%peak_bound = max(self%peak_bound,need)
        if( allocated(self%work) ) THROW_HARD('FLEX solve workspace still in use')
        allocate(coupled_workspace :: self%work)
        self%solution => system%x
        select type(w => self%work)
            type is(coupled_workspace)
                w%n = n
                w%m = size(system%dep)
                w%k = k
                w%group = self%group
                w%traffic => self%traffic
                w%lap => system%lap
                call setup(w,system)
        end select
    end subroutine load

    subroutine setup( w, sys )
        type(coupled_workspace),  intent(inout) :: w
        class(flex_solve_system), intent(in)    :: sys
        type(mlx_custom_kernel_spec) :: s
        type(mlx_array)              :: sh, table, dep, rhs, full, volume, crop, mask
        type(mlx_array), allocatable :: parts(:)
        real,            allocatable :: window(:,:,:), scales(:,:)
        integer,         allocatable :: shells(:,:,:)
        integer      :: n, m, k, nv, np, i, j, l, d, r, st, dims(4), t, c(2)
        real(real64) :: start
        n = w%n
        m = w%m
        k = w%k
        r = n/2
        nv = size(sys%slots)
        np = size(sys%density,1)
        dims = [m/2+1,m,m,k]
        s%name = 'simple_flex_couple'
        s%source = COUPLE_SRC
        s%cuda_source = COUPLE_SRC
        s%header = GPU_KERNEL_PLAIN
        s%input_names = [character(len=7) :: 'xr','xi','weights','slots','pairs','dims']
        s%output_names = [character(len=2) :: 'yr','yi']
        s%grid = [256*((nv*k+255)/256),1,1]
        s%threadgroup = [256,1,1]
        s%output_shapes = [dims,dims]
        s%output_ranks = [4,4]
        s%output_dtypes = [MLX_DTYPES%float32,MLX_DTYPES%float32]
        call w%couple%new(s,status=st)
        if( st /= 0 ) THROW_HARD('FLEX coupled product: '//mlx_last_error())
        ! A zero column precedes each packed table. Take uses one-based indices.
        start = omp_get_wtime()
        w%slots = mlx_from(sys%slots+1)
        w%pairs = mlx_from(sys%pairs)
        w%gram_dims = mlx_from([nv,k,0,np])
        w%inv_dims = mlx_from([nv,k,1,np])
        dep = mlx_from(cshift(sys%dep,m/2))
        call sent(w,nv+k*k+8+m,5,start)
        if( associated(w%lap) ) call w%lap('solve setup')
        call bank(w,sys,dep)
        if( associated(w%lap) ) call w%lap('device Gram transforms')
        allocate(shells(r+1,n,n),window(n,n,n),scales(r+2,k))
        do l = 0,n-1
            do j = 0,n-1
                do i = 0,r
                    d = i*i+min(j,n-j)**2+min(l,n-l)**2
                    shells(i+1,j+1,l+1) = 1+min(r+1,nint(sqrt(real(d))))
                end do
            end do
        end do
        window = 1.
        if( associated(sys%mask) ) window = sys%mask
        w%has_ridge = associated(sys%ridge)
        start = omp_get_wtime()
        w%support = reshape(mlx_from(window),[n,n,n,1])
        sh = mlx_from(shells)
        w%outside = reshape(merge(mlx_zeros_like(sh)+1,mlx_zeros_like(sh),sh>r+1),[r+1,n,n,1])
        w%lambda = reshape(mlx_from(sys%lambda),[1,1,1,k])
        w%inverse = mlx_from(sys%inverse)
        call sent(w,n**3+size(shells)+k+size(sys%inverse),4,start)
        if( w%has_ridge )then
            scales = 0.
            d = min(r,size(sys%ridge,2))
            scales(2:d+1,:) = transpose(sys%ridge(:,:d))
            start = omp_get_wtime()
            table = mlx_from(scales)
            w%ridge = mlx_take(table,sh,dim=1)
            call sent(w,size(scales),1,start)
        endif
        if( associated(w%lap) ) call w%lap('solve weights')
        start = omp_get_wtime()
        rhs = mlx_from(sys%rhs)
        crop = reshape(mlx_from(sys%crop),[n,n,n,1])
        call sent(w,2*size(sys%rhs)+n**3,2,start)
        d = (m-n)/2
        allocate(parts(w%nbatches()))
        do t = 1, size(parts)
            c = w%batch(t)
            full = expand(w,mlx_slice(rhs,[c(1),1],[c(2),size(sys%rhs,2)]))
            volume = mlx_fftshift(mlx_irfftn(full,dims=XYZ,n=[m,m,m],norm=MLX_FFT_NORMS%forward),dims=XYZ)
            mask = mlx_slice(volume,[d+1,d+1,d+1,1],[d+n,d+n,d+n,c(2)-c(1)+1])/crop
            parts(t) = lowpass(w,mask)*w%support
            call full%kill()
            call volume%kill()
            call mask%kill()
            if( size(parts) > 1 ) call evaluate(w,[parts(t)])
        end do
        w%b = joined(parts)
        w%x = mlx_zeros_like(w%b)
        if( associated(w%lap) ) call evaluate(w,[w%b,w%x])
        if( associated(w%lap) ) call w%lap('allocate and finalize RHS')
    end subroutine setup

    function expand( w, packed ) result(full)
        type(coupled_workspace), intent(in) :: w
        type(mlx_array),         intent(in) :: packed
        type(mlx_array) :: full, padded
        padded = mlx_pad(mlx_permute(packed,[2,1]),[1,0],[0,0])
        full = mlx_take(padded,w%slots,dim=1)
    end function expand

    ! The density already includes the ratio of padded to native voxel counts.
    ! Shift the envelope to the FFT origin and keep the transformed pairs on the card.
    subroutine bank( w, sys, line )
        type(coupled_workspace),  intent(inout) :: w
        class(flex_solve_system), intent(in)    :: sys
        type(mlx_array),          intent(in)    :: line
        type(mlx_array) :: env, density, slab, full, psf, divided
        type(mlx_array), allocatable :: parts(:)
        integer      :: m, np, ns, t, lo, hi
        real(real64) :: start
        m = w%m
        np = size(sys%density,1)
        ns = size(sys%density,2)
        start = omp_get_wtime()
        density = mlx_from(sys%density)
        call sent(w,np*ns,1,start)
        env = reshape(line,[m,1,1,1])*reshape(line,[1,m,1,1])*reshape(line,[1,1,m,1])
        allocate(parts((np+w%group-1)/w%group))
        do t=1,size(parts)
            lo = 1+(t-1)*w%group
            hi = min(t*w%group,np)
            slab = mlx_slice(density,[lo,1],[hi,ns])
            full = expand(w,slab)
            psf = mlx_irfftn(cmplx(full,mlx_zeros_like(full)),dims=XYZ,n=[m,m,m])
            divided = merge(psf/env,mlx_zeros_like(psf),abs(env)>sys%dep_floor)
            parts(t) = real(mlx_rfftn(divided,dims=XYZ))
            ! Finish each slab before starting another to bound transform scratch.
            call evaluate(w,[parts(t)])
        end do
        w%gram = mlx_concatenate(parts,dim=4)
        if( associated(w%lap) ) call evaluate(w,[w%gram])
        do t=1,size(parts)
            call parts(t)%kill()
        end do
    end subroutine bank

    function lowpass( w, a ) result(field)
        type(coupled_workspace), intent(in) :: w
        type(mlx_array),         intent(in) :: a
        type(mlx_array) :: field
        ! Subtract the rejected shells. The retained signal then avoids the
        ! round-trip error of the native FFT pair at each projection.
        field = a-mlx_irfftn(mlx_rfftn(a,dims=XYZ)*w%outside,dims=XYZ)
    end function lowpass

    ! the transform batches the k components are split over, one where the card holds them together
    pure integer function nbatches( self )
        class(coupled_workspace), intent(in) :: self
        nbatches = (self%k+self%group-1)/self%group
    end function nbatches

    ! the first and last component of batch t
    pure function batch( self, t ) result(c)
        class(coupled_workspace), intent(in) :: self
        integer,                  intent(in) :: t
        integer :: c(2)
        c = [1+(t-1)*self%group,min(t*self%group,self%k)]
    end function batch

    ! The batches side by side in the component dimension. The graph keeps what it needs of them.
    function joined( parts ) result(whole)
        type(mlx_array), intent(inout) :: parts(:)
        type(mlx_array) :: whole
        integer         :: t
        whole = parts(1)
        if( size(parts) > 1 ) whole = mlx_concatenate(parts,dim=4)
        do t = 1, size(parts)
            call parts(t)%kill()
        end do
    end function joined

    ! A common spatial translation cancels between the padded transforms. Padding
    ! at the high end and cropping at the origin therefore gives the centred product.
    ! Over several batches each one is finished before the next starts: only the
    ! spectra on either side of the coupled product are held for all components.
    function apply( w, x, pre ) result(y)
        class(coupled_workspace), intent(inout) :: w
        type(mlx_array),          intent(in)    :: x
        logical,                  intent(in)    :: pre
        type(mlx_array) :: y, masked, native, padded, xr, xi, yr, yi, spectrum, volume, crop, prior
        type(mlx_array), allocatable :: parts(:), re(:), im(:), ridged(:)
        integer :: n, m, h, st, t, nb, c(2)
        logical :: ridge
        n = w%n
        m = w%m
        h = m/2+1
        nb = w%nbatches()
        ridge = w%has_ridge .and. .not. pre
        masked = x*w%support
        allocate(re(nb),im(nb),ridged(nb))
        do t = 1, nb
            c = w%batch(t)
            crop = mlx_slice(masked,[1,1,1,c(1)],[n,n,n,c(2)])
            native = mlx_rfftn(crop,dims=XYZ)
            padded = mlx_rfftn(crop-mlx_irfftn(native*w%outside,dims=XYZ),dims=XYZ,n=[m,m,m])
            re(t) = real(padded)
            im(t) = aimag(padded)
            if( ridge ) ridged(t) = mlx_irfftn(native*mlx_slice(w%ridge,[1,1,1,c(1)],[n/2+1,n,n,c(2)]),dims=XYZ)
            call crop%kill()
            call native%kill()
            call padded%kill()
            if( nb == 1 ) cycle
            call evaluate(w,[re(t),im(t)])
            if( ridge ) call evaluate(w,[ridged(t)])
        end do
        xr = joined(re)
        xi = joined(im)
        if( associated(w%lap) )then
            call evaluate(w,[xr,xi])
            if( pre )then
                call w%lap('preconditioner forward FFT and window')
            else
                call w%lap('operator forward FFT and window')
            endif
        endif
        if( pre )then
            call w%couple%apply([xr,xi,w%inverse,w%slots,w%pairs,w%inv_dims],parts,st)
        else
            call w%couple%apply([xr,xi,w%gram,w%slots,w%pairs,w%gram_dims],parts,st)
        endif
        if( st /= 0 ) THROW_HARD('FLEX coupled multiply: '//mlx_last_error())
        call w%traffic%called(1)
        yr = parts(1)
        yi = parts(2)
        call parts(1)%kill()
        call parts(2)%kill()
        if( nb > 1 .or. associated(w%lap) ) call evaluate(w,[yr,yi])
        call xr%kill()
        call xi%kill()
        if( associated(w%lap) )then
            if( pre )then
                call w%lap('preconditioner coupled multiply')
            else
                call w%lap('operator coupled multiply')
            endif
        endif
        deallocate(parts)
        allocate(parts(nb))
        do t = 1, nb
            c = w%batch(t)
            spectrum = cmplx(mlx_slice(yr,[1,1,1,c(1)],[h,m,m,c(2)]),mlx_slice(yi,[1,1,1,c(1)],[h,m,m,c(2)]))
            volume = mlx_irfftn(spectrum,dims=XYZ,n=[m,m,m])
            crop = mlx_slice(volume,[1,1,1,1],[n,n,n,c(2)-c(1)+1])
            parts(t) = lowpass(w,crop)*w%support
            call spectrum%kill()
            call volume%kill()
            call crop%kill()
            if( nb > 1 ) call evaluate(w,[parts(t)])
        end do
        y = joined(parts)
        if( .not.pre )then
            y = y+masked*w%lambda
            if( ridge )then
                prior = joined(ridged)
                y = y+prior*w%support
            endif
        endif
        if( associated(w%lap) )then
            call evaluate(w,[y])
            if( pre )then
                call w%lap('preconditioner inverse FFT and window')
            else
                call w%lap('operator inverse FFT and window')
            endif
        endif
    end function apply

    subroutine sent( w, count, calls, start )
        class(coupled_workspace), intent(inout) :: w
        integer,                  intent(in)    :: count, calls
        real(real64),             intent(in)    :: start
        call w%traffic%add_copies(omp_get_wtime()-start)
        call w%traffic%called(calls)
        call w%traffic%add_sent(GPU_SENT_VOLUMES,4_int64*count)
    end subroutine sent

    subroutine evaluate( w, arrays )
        class(coupled_workspace), intent(inout) :: w
        type(mlx_array),          intent(in)    :: arrays(:)
        real(real64) :: start
        integer      :: st
        start = omp_get_wtime()
        call mlx_eval(arrays,status=st)
        if( st /= 0 ) THROW_HARD('FLEX solve evaluation: '//mlx_last_error())
        call w%traffic%add_wait(omp_get_wtime()-start)
        call w%traffic%called(1)
        call w%traffic%note_memory(mlx_peak_memory(),mlx_active_memory(),cache=mlx_cache_memory())
    end subroutine evaluate

    subroutine fetch( w, a, host, category )
        class(coupled_workspace), intent(inout) :: w
        type(mlx_array),          intent(in)    :: a
        real, contiguous,         intent(out)   :: host(..)
        integer,                  intent(in)    :: category
        integer      :: st
        real(real64) :: start
        start = omp_get_wtime()
        call mlx_to(host,a,status=st)
        if( st /= 0 ) THROW_HARD('FLEX solve fetch: '//mlx_last_error())
        call w%traffic%called(1)
        call w%traffic%add_copies(omp_get_wtime()-start)
        call w%traffic%add_fetched(category,4_int64*size(host,kind=int64))
    end subroutine fetch

    ! Each fetched entry is the sum of one x-line. Concatenate the independent
    ! norms of an update so they cross the device boundary together.
    subroutine dots( w, lines, values )
        class(coupled_workspace), intent(inout) :: w
        type(mlx_array),          intent(in)    :: lines(:)
        real(real64),             intent(out)   :: values(:)
        type(mlx_array) :: all_lines
        real, allocatable :: host(:,:)
        integer :: i
        allocate(host(w%n*w%n*w%k,size(lines)))
        all_lines = reshape(mlx_concatenate(lines,dim=3),shape(host))
        call evaluate(w,[all_lines])
        call fetch(w,all_lines,host,GPU_FETCHED_SOLVE_SUMS)
        do i=1,size(lines)
            values(i) = sum(real(host(:,i),real64))
        end do
        if( associated(w%lap) ) call w%lap('PCG dot reduction')
    end subroutine dots

    subroutine norms( self, bb, xx )
        class(coupled_workspace), intent(inout) :: self
        real(real64),             intent(out)   :: bb, xx
        type(mlx_array) :: db
        real(real64)    :: values(1)
        db = sum(self%b*self%b,dim=1)
        call dots(self,[db],values)
        self%bb = values(1)
        bb = self%bb
        xx = 0.d0
    end subroutine norms

    subroutine residual( self, warm, rr, hh, bh )
        class(coupled_workspace), intent(inout) :: self
        logical,                  intent(in)    :: warm
        real(real64),             intent(out)   :: rr, hh, bh
        if( warm ) THROW_HARD('FLEX requires a zero start')
        self%r = self%b
        rr = self%bb
        hh = 0.d0
        bh = 0.d0
    end subroutine residual

    subroutine zero_start( self )
        class(coupled_workspace), intent(inout) :: self
        self%x = mlx_zeros_like(self%b)
        self%r = self%b
    end subroutine zero_start

    subroutine rescale( self, scale, rr, xx )
        class(coupled_workspace), intent(inout) :: self
        real,                     intent(in)    :: scale
        real(real64),             intent(out)   :: rr, xx
        rr = self%bb
        xx = 0.d0
        THROW_HARD('cannot rescale a zero-start FLEX solve')
    end subroutine rescale

    function precondition( self ) result(value)
        class(coupled_workspace), intent(inout) :: self
        real(real64)    :: value, values(1)
        type(mlx_array) :: dz
        self%z = apply(self,self%r,.true.)
        dz = sum(self%r*self%z,dim=1)
        call dots(self,[dz],values)
        value = values(1)
    end function precondition

    subroutine first_direction( self )
        class(coupled_workspace), intent(inout) :: self
        self%p = self%z
    end subroutine first_direction

    subroutine direction( self, beta )
        class(coupled_workspace), intent(inout) :: self
        real,                     intent(in)    :: beta
        self%p = self%z+beta*self%p
    end subroutine direction

    function curvature( self ) result(value)
        class(coupled_workspace), intent(inout) :: self
        real(real64)    :: value, values(1)
        type(mlx_array) :: dh
        self%hp = apply(self,self%p,.false.)
        dh = sum(self%p*self%hp,dim=1)
        call dots(self,[dh],values)
        value = values(1)
    end function curvature

    subroutine advance( self, alpha, replace, need_z, norms )
        class(coupled_workspace), intent(inout) :: self
        real,                     intent(in)    :: alpha
        logical,                  intent(in)    :: replace, need_z
        type(pcg_step_norms),     intent(out)   :: norms
        type(mlx_array) :: dr, dx, dp, dz, hx
        real(real64)    :: values(4)
        self%x = self%x+alpha*self%p
        if( replace )then
            hx = apply(self,self%x,.false.)
            self%r = self%b-hx
            ! Finish the replacement transform before building a second transform
            ! for preconditioning. Ordinary steps stay lazy up to the line sums.
            if( need_z ) call evaluate(self,[self%r])
        else
            self%r = self%r-alpha*self%hp
        endif
        dr = sum(self%r*self%r,dim=1)
        dx = sum(self%x*self%x,dim=1)
        dp = sum(self%p*self%p,dim=1)
        values(4) = 0.d0
        if( need_z )then
            self%z = apply(self,self%r,.true.)
            dz = sum(self%r*self%z,dim=1)
            call dots(self,[dr,dx,dp,dz],values)
        else
            call dots(self,[dr,dx,dp],values(:3))
        endif
        norms%rr = values(1)
        norms%xx = values(2)
        norms%pp = values(3)
        norms%rz = values(4)
    end subroutine advance

    subroutine finish( self )
        class(flex_solve_device_mlx), intent(inout) :: self
        select type(w => self%work)
            type is(coupled_workspace)
                if( associated(self%solution) ) call fetch(w,w%x,self%solution,GPU_FETCHED_VOLUMES)
        end select
        call release(self)
        call self%traffic%note_memory(mlx_peak_memory(),mlx_active_memory(),cache=mlx_cache_memory())
    end subroutine finish

    subroutine release( self )
        class(flex_solve_device_mlx), intent(inout) :: self
        if( allocated(self%work) )then
            select type(w => self%work)
                type is(coupled_workspace)
                    call w%couple%kill()
                    call w%slots%kill()
                    call w%pairs%kill()
                    call w%gram_dims%kill()
                    call w%inv_dims%kill()
                    call w%gram%kill()
                    call w%inverse%kill()
                    call w%support%kill()
                    call w%outside%kill()
                    call w%ridge%kill()
                    call w%lambda%kill()
                    call w%b%kill()
                    call w%x%kill()
                    call w%r%kill()
                    call w%p%kill()
                    call w%hp%kill()
                    call w%z%kill()
            end select
            deallocate(self%work)
        endif
        nullify(self%solution)
    end subroutine release

    subroutine kill( self )
        class(flex_solve_device_mlx), intent(inout) :: self
        call release(self)
        nullify(self%traffic,self%budget)
        self%resident = .false.
        self%peak_bound = 0_int64
        self%room = -1_int64
        self%group = 0
    end subroutine kill

end module simple_flex_solve_device_mlx
