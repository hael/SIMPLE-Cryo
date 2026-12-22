!@descr: the nonuniform filter's device on the GPU through mlx-fortran: the candidates, costs, label field and composition
! Made by the filter's factory and held behind the port. It knows arrays, never the filter's module state. One
! thread calls it, outside every parallel region. The candidates are transformed with the library's FFT, the costs
! smoothed by one kernel (a box mean along an axis, a direct windowed sum with clamped ends, a thread a voxel), the
! level labels chosen with the library's array operations. The Potts weight's sum over voxels is fetched and summed on
! the host in double in mask order, so it is the same at any host team; the host sweeps the labels.
module simple_nu_filter_device_mlx
use, intrinsic :: iso_fortran_env, only: int32, int64, real32, real64
use omp_lib,                       only: omp_get_wtime
use mlxf,                          only: mlx_array, mlx_custom_kernel, mlx_custom_kernel_spec, mlx_from, mlx_to, mlx_eval, &
    &mlx_default_device, mlx_active_memory, mlx_peak_memory, mlx_last_error, MLX_DEVICES, MLX_DTYPES, mlx_rfftn, &
    &mlx_irfftn, mlx_take, mlx_astype, mlx_isfinite, mlx_slice, mlx_pad, merge, min, max, abs, sum, reshape, maxval, &
    &MLX_FFT_NORMS
use simple_defs,                   only: TINY
use simple_nu_filter_device,       only: nu_filter_device, NU_DEVICE_LABELS, NU_SOFTEN_UNSETTLED
use simple_gpu_device,             only: release_gpu_buffers
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_VOLUMES, GPU_FETCHED_VOLUMES, GPU_START_DEVICE
use simple_gpu_kernel_text,        only: GPU_KERNEL_PLAIN
use simple_gpu_array_device,       only: gpu_array
use simple_gpu_array_mlx,          only: held_array
implicit none

public :: nu_filter_device_mlx
private

integer,          parameter :: THREADGROUP = 256
character(len=1), parameter :: NL          = achar(10)
! One thread a voxel g of the box dims(1:3) (the first fastest): the mean of src over the window -dims(5):dims(6)
! about it along axis dims(4) (0, 1 or 2), the line's ends repeated, added in the window's order
character(len=*), parameter :: BOX_BODY = &
    &'uint g = thread_position_in_grid.x;'//NL// &
    &'int n1 = dims[0]; int n2 = dims[1]; int n3 = dims[2];'//NL// &
    &'if (g >= (uint)(n1 * n2 * n3)) return;'//NL// &
    &'int ax = dims[3]; int le = dims[4]; int re = dims[5];'//NL// &
    &'int i = (int)(g % (uint)n1); int j = (int)((g / (uint)n1) % (uint)n2); int k = (int)(g / (uint)(n1 * n2));'//NL// &
    &'int n = ax == 0 ? n1 : (ax == 1 ? n2 : n3);'//NL// &
    &'int st = ax == 0 ? 1 : (ax == 1 ? n1 : n1 * n2);'//NL// &
    &'int p = ax == 0 ? i : (ax == 1 ? j : k);'//NL// &
    &'float s = 0.0f;'//NL// &
    &'for (int t = -le; t <= re; ++t) {'//NL// &
    &'  int q = p + t;'//NL// &
    &'  q = q < 0 ? 0 : (q > n - 1 ? n - 1 : q);'//NL// &
    &'  s += src[(int)g + (q - p) * st];'//NL// &
    &'}'//NL// &
    &'dst[g] = s / (float)(le + re + 1);'//NL
! One thread a voxel g of the box dims(1:3): the least of src + dims(6) * t * t over the offsets t = -dims(5):dims(5)
! along axis dims(4) that stay in the box. With dims(6) = 1, three passes (one an axis) turn 0 on a field and a far
! value elsewhere into the squared distance to the field within the window; with 0, a window's least value
character(len=*), parameter :: NEAR_BODY = &
    &'uint g = thread_position_in_grid.x;'//NL// &
    &'int n1 = dims[0]; int n2 = dims[1]; int n3 = dims[2];'//NL// &
    &'if (g >= (uint)(n1 * n2 * n3)) return;'//NL// &
    &'int ax = dims[3]; int w = dims[4]; int sq = dims[5];'//NL// &
    &'int i = (int)(g % (uint)n1); int j = (int)((g / (uint)n1) % (uint)n2); int k = (int)(g / (uint)(n1 * n2));'//NL// &
    &'int n = ax == 0 ? n1 : (ax == 1 ? n2 : n3);'//NL// &
    &'int st = ax == 0 ? 1 : (ax == 1 ? n1 : n1 * n2);'//NL// &
    &'int p = ax == 0 ? i : (ax == 1 ? j : k);'//NL// &
    &'int lo = p < w ? -p : -w;'//NL// &
    &'int hi = p + w > n - 1 ? n - 1 - p : w;'//NL// &
    &'float m = src[g];'//NL// &
    &'for (int t = lo; t <= hi; ++t) {'//NL// &
    &'  float v = src[(int)g + t * st] + (float)(sq * t * t);'//NL// &
    &'  m = v < m ? v : m;'//NL// &
    &'}'//NL// &
    &'dst[g] = m;'//NL
! One thread a line g of the box dims(1:3) along axis dims(4) (the two other coordinates, the lower fastest): the
! reach src carried along the line through background (bg above a half), forward then backward; a voxel of the
! line is reached when it is background and it, or a reached voxel joined to it by background on the line, is in src
character(len=*), parameter :: FLOOD_BODY = &
    &'uint g = thread_position_in_grid.x;'//NL// &
    &'int n1 = dims[0]; int n2 = dims[1]; int n3 = dims[2]; int ax = dims[3];'//NL// &
    &'int n = ax == 0 ? n1 : (ax == 1 ? n2 : n3);'//NL// &
    &'int na = ax == 0 ? n2 : n1;'//NL// &
    &'int nb = ax == 2 ? n2 : n3;'//NL// &
    &'if (g >= (uint)(na * nb)) return;'//NL// &
    &'int a = (int)(g % (uint)na); int b = (int)(g / (uint)na);'//NL// &
    &'int st = ax == 0 ? 1 : (ax == 1 ? n1 : n1 * n2);'//NL// &
    &'int base = ax == 0 ? (a + b * n2) * n1 : (ax == 1 ? a + b * n1 * n2 : a + b * n1);'//NL// &
    &'float r = 0.0f;'//NL// &
    &'for (int p = 0; p < n; ++p) {'//NL// &
    &'  int q = base + p * st;'//NL// &
    &'  r = bg[q] > 0.5f ? (src[q] > r ? src[q] : r) : 0.0f;'//NL// &
    &'  dst[q] = r;'//NL// &
    &'}'//NL// &
    &'r = 0.0f;'//NL// &
    &'for (int p = n - 1; p >= 0; --p) {'//NL// &
    &'  int q = base + p * st;'//NL// &
    &'  r = bg[q] > 0.5f ? (dst[q] > r ? dst[q] : r) : 0.0f;'//NL// &
    &'  dst[q] = r;'//NL// &
    &'}'//NL
! the rounds the corner's reach may take before the passes are left to the host, the value that stands for no field
! within a window (a whole number that stays exact in float32 with any squared distance added), and the widest
! growth or edge that keeps it so
integer,          parameter :: REACH_ROUNDS = 64
real(real32),     parameter :: FAR          = 4.0e6_real32
integer,          parameter :: WIDEST       = 1000

type, extends(nu_filter_device) :: nu_filter_device_mlx
    private
    type(mlx_custom_kernel)        :: box                    ! the box mean of the bank's box
    type(mlx_custom_kernel)        :: near, flood            ! the envelope's passes: a window's least, a line's reach
    integer                        :: env_n   = 0            ! the box the envelope's kernels were made for
    type(gpu_traffic), pointer     :: traffic => null()      ! the owner's: what crosses is counted there
    type(mlx_array)                :: lmask                  ! the support, float32 1 or 0
    type(mlx_array)                :: supp_idx               ! the support's flat indices (1-based) in mask order
    integer                        :: nsupp = 0
    type(mlx_array)                :: cand_e(NU_DEVICE_LABELS), cand_o(NU_DEVICE_LABELS) ! each label's candidate pair
    type(mlx_array)                :: raw(NU_DEVICE_LABELS), own(NU_DEVICE_LABELS) ! its raw and own smoothed cost
    real(real32),      allocatable :: radii(:)
    logical,           allocatable :: support(:,:,:)
    real(real32)                   :: cap        = 0.
    integer                        :: n          = 0
    integer                        :: nlab       = 0
    integer                        :: box_n      = 0         ! the box the kernel was made for
    integer(int64)                 :: largest    = -1_int64
    integer(int64)                 :: sent       = 0_int64
    integer(int64)                 :: fetched    = 0_int64
    integer                        :: nbanks     = 0
    real(real64)                   :: seconds(4) = 0._real64 ! bank, levels, compose, the envelope's passes
    logical                        :: exists     = .false.
  contains
    procedure :: new
    procedure :: bank
    procedure :: levels
    procedure :: compose
    procedure :: soften
    procedure :: describe
    procedure :: kill
    procedure, private :: tent
    procedure, private :: near3
    procedure, private :: flood3
    procedure, private :: kept_map
    procedure, private :: smooth
    procedure, private :: release_bank
end type nu_filter_device_mlx

contains

    ! Takes the GPU as the session left it; status 0, or why not
    subroutine new( self, largest_buffer, traffic, status, message )
        class(nu_filter_device_mlx),    intent(inout) :: self
        integer(int64),                 intent(in)    :: largest_buffer
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        call self%kill
        status  = 1
        message = ''
        call traffic%called(1)
        if( mlx_default_device() /= MLX_DEVICES%gpu )then
            message = 'no GPU session holds the GPU'
            return
        endif
        self%traffic => traffic
        self%largest =  largest_buffer
        self%exists  =  .true.
        status       =  0
    end subroutine new

    subroutine bank( self, even, odd, even_tap, odd_tap, lmask, wtabs, nrung, radii, sigma0, cap, status, message, &
        &aux_even, aux_odd, kept_even, kept_odd )
        class(nu_filter_device_mlx),   intent(inout) :: self
        real,                          intent(in)    :: even(:,:,:), odd(:,:,:), even_tap(:,:,:), odd_tap(:,:,:)
        logical,                       intent(in)    :: lmask(:,:,:)
        real,                          intent(in)    :: wtabs(0:,:), radii(:), sigma0, cap
        integer,                       intent(in)    :: nrung
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real,             optional,    intent(in)    :: aux_even(:,:,:), aux_odd(:,:,:)
        class(gpu_array), optional,    intent(in)    :: kept_even, kept_odd
        integer(int32), allocatable :: shell(:,:,:)
        type(mlx_array) :: e, o, fe, fo, shell_a, w, hiv, r1, r2, u
        integer(int64)  :: nsent
        real(real64)    :: t0
        integer         :: n, l, a, b, c, h, k, m
        logical         :: l_kept
        t0      = omp_get_wtime()
        status  = 1
        message = ''
        if( .not. self%exists )then
            message = 'the device was not made'
            return
        endif
        call self%release_bank
        n = size(even,1)
        if( any(shape(odd) /= n) .or. any(shape(even_tap) /= n) .or. any(shape(odd_tap) /= n) .or. &
            &any(shape(lmask) /= n) .or. mod(n,2) /= 0 )then
            message = 'the pair is not one even cube'
            return
        endif
        self%nlab = size(radii)
        if( self%nlab < nrung .or. self%nlab > nrung + 1 .or. size(wtabs,2) < nrung .or. self%nlab > NU_DEVICE_LABELS )then
            message = 'the labels and the rungs disagree'
            return
        endif
        if( self%nlab > nrung )then
            if( .not. (present(aux_even) .and. present(aux_odd)) )then
                message = 'the auxiliary label has no pair'
                return
            endif
        endif
        l_kept = present(kept_even)
        if( l_kept .neqv. present(kept_odd) )then
            message = 'one half of the pair is kept on the GPU and the other is not'
            return
        endif
        if( self%largest >= 0_int64 .and. 8_int64 * int(n/2+1, int64) * int(n, int64)**2 > self%largest )then
            message = 'a spectrum of the box exceeds the largest buffer'
            return
        endif
        call make_box_kernel(self, n, status)
        if( status /= 0 )then
            message = 'the box kernel cannot be made: '//mlx_last_error()
            return
        endif
        self%n       = n
        self%cap     = cap
        self%radii   = radii
        self%support = lmask
        self%nsupp   = count(lmask)
        call support_index
        ! the shells of the half spectrum, as the host's logical addresses give them
        allocate(shell(n/2+1,n,n))
        do c = 1, n
            m = c - 1
            if( c > n/2 ) m = c - 1 - n
            do b = 1, n
                k = b - 1
                if( b > n/2 ) k = b - 1 - n
                do a = 1, n/2+1
                    h = a - 1
                    shell(a,b,c) = int(nint(sqrt(real(h*h + k*k + m*m))) + 1, int32)
                end do
            end do
        end do
        nsent = 12_int64 * int(n, int64)**3 + 4_int64 * size(shell, kind=int64)
        if( l_kept )then
            call self%kept_map(kept_even, even, e, status, message)
            if( status == 0 ) call self%kept_map(kept_odd, odd, o, status, message)
            if( status /= 0 )then
                call e%kill()
                call o%kill()
                call self%release_bank
                return
            endif
        else
            e     = mlx_from(even)
            o     = mlx_from(odd)
            nsent = nsent + 8_int64 * int(n, int64)**3
            call self%traffic%called(2)
        endif
        self%lmask = mlx_astype(mlx_from(merge(1._real32, 0._real32, lmask)), MLX_DTYPES%float32)
        fe = mlx_rfftn(mlx_from(even_tap), norm=MLX_FFT_NORMS%forward)
        fo = mlx_rfftn(mlx_from(odd_tap),  norm=MLX_FFT_NORMS%forward)
        shell_a = mlx_from(shell)
        call self%traffic%called(4)
        self%sent = self%sent + nsent
        call self%traffic%add_sent(GPU_SENT_VOLUMES, nsent)
        do l = 1, nrung
            ! the shell's weight: the radial low-pass and the octant swaps of the host's transform commute
            w = mlx_take(mlx_from(wtabs(:,l)), shell_a)
            self%cand_e(l) = mlx_irfftn(fe * w, n=[n,n,n], norm=MLX_FFT_NORMS%forward)
            self%cand_o(l) = mlx_irfftn(fo * w, n=[n,n,n], norm=MLX_FFT_NORMS%forward)
            call w%kill()
        end do
        if( self%nlab > nrung )then
            self%cand_e(self%nlab) = mlx_from(aux_even)
            self%cand_o(self%nlab) = mlx_from(aux_odd)
            self%sent = self%sent + 8_int64 * int(n, int64)**3
            call self%traffic%add_sent(GPU_SENT_VOLUMES, 8_int64 * int(n, int64)**3)
        endif
        hiv = mlx_from([real(0.5_real64 / real(sigma0, real64)**2, real32)])
        do l = 1, self%nlab
            r1 = e - self%cand_o(l)
            r2 = self%cand_e(l) - o
            u  = min((r1 * r1 + r2 * r2) * hiv, cap)
            u  = merge(u, mlx_from(cap), mlx_isfinite(u))
            self%raw(l) = u * self%lmask
            call self%smooth(self%raw(l), self%radii(l), self%own(l), status)
            if( status == 0 ) call mlx_eval([self%cand_e(l), self%cand_o(l), self%raw(l), self%own(l)], status=status)
            call self%traffic%called(12)
            if( status /= 0 )then
                message = 'the bank of the nonuniform filter failed: '//mlx_last_error()
                exit
            endif
        end do
        call e%kill()
        call o%kill()
        call fe%kill()
        call fo%kill()
        call shell_a%kill()
        call hiv%kill()
        call r1%kill()
        call r2%kill()
        call u%kill()
        if( status /= 0 )then
            call self%release_bank
            return
        endif
        self%nbanks     = self%nbanks + 1
        self%seconds(1) = self%seconds(1) + (omp_get_wtime() - t0)
        ! a call's uploads, evaluations and fetches are not told apart: its seconds are the pass's wait
        call self%traffic%add_wait(omp_get_wtime() - t0)

    contains

        subroutine support_index
            integer(int32), allocatable :: idx(:)
            integer :: ii, jj, kk, iv
            allocate(idx(self%nsupp))
            iv = 0
            do kk = 1, n
                do jj = 1, n
                    do ii = 1, n
                        if( .not. lmask(ii,jj,kk) ) cycle
                        iv = iv + 1
                        idx(iv) = int(ii + n * (jj - 1) + n * n * (kk - 1), int32)
                    end do
                end do
            end do
            self%supp_idx = mlx_from(idx)
        end subroutine support_index

    end subroutine bank

    ! The map another device left on the GPU as a: taken only when it is this library's, of the host copy's box, and
    ! equal to the host's on the line through the box's centre, which is fetched for it
    subroutine kept_map( self, kept, host, a, status, message )
        class(nu_filter_device_mlx),   intent(inout) :: self
        class(gpu_array),              intent(in)    :: kept
        real,                          intent(in)    :: host(:,:,:)
        type(mlx_array),               intent(inout) :: a
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_array) :: line
        real, allocatable :: got(:)
        integer :: n, c
        logical :: ok
        status  = 1
        message = ''
        n       = size(host,1)
        c       = n / 2 + 1
        call held_array(kept, a, ok)
        if( .not. ok )then
            message = 'the kept map is not an array of this device''s library'
            return
        endif
        if( a%ndim() /= 3 )then
            message = 'the kept map is not a volume'
            return
        endif
        if( any(a%shape() /= n) )then
            message = 'the kept map is not of the pair''s box'
            return
        endif
        allocate(got(n))
        line = reshape(mlx_slice(a, [1,c,c], [n,c,c]), [n])
        call mlx_to(got, line, status=status)
        call line%kill()
        call self%traffic%called(2)
        self%fetched = self%fetched + 4_int64 * int(n, int64)
        call self%traffic%add_fetched(GPU_FETCHED_VOLUMES, 4_int64 * int(n, int64))
        if( status /= 0 )then
            message = 'the kept map cannot be read: '//mlx_last_error()
            return
        endif
        if( any(got /= host(:,c,c)) )then
            status  = 1
            message = 'the kept map is not the pair''s: it differs from the host''s on the line through the centre'
        endif
    end subroutine kept_map

    subroutine levels( self, labels, mean_gap, own, raw, status, message )
        class(nu_filter_device_mlx),   intent(inout) :: self
        integer,                       intent(out)   :: labels(:,:,:)
        real,                          intent(out)   :: mean_gap
        real,                          intent(out)   :: own(:,:), raw(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_array), allocatable :: lvl(:)
        real(real32),    allocatable :: labf(:,:,:), gap(:), valid(:)
        type(mlx_array) :: sel, inc, best, second, cur_v, gapa, oka, onev
        real(real64)    :: t0, gsum
        integer(int64)  :: nvox
        integer         :: n, l, il, iv
        t0      = omp_get_wtime()
        status  = 1
        message  = ''
        mean_gap = 0.
        labels   = 1
        n       = self%n
        if( .not. self%exists .or. n < 1 )then
            message = 'no bank on the device'
            return
        endif
        if( any(shape(labels) /= n) .or. size(own,1) /= self%nsupp .or. size(own,2) /= self%nlab .or. &
            &any(shape(raw) /= shape(own)) )then
            message = 'the labels or costs asked for do not match the bank'
            return
        endif
        ! the level loop: label il against the incumbent, both smoothed at il's radius, strictly cheaper to win
        status = 0
        sel    = self%lmask * 0._real32 + 1._real32
        allocate(lvl(self%nlab))
        do il = 2, self%nlab
            do l = 1, il - 1
                call self%smooth(self%raw(l), self%radii(il), lvl(l), status)
                if( status /= 0 ) exit
            end do
            if( status == 0 )then
                inc = lvl(1)
                do l = 2, il - 1
                    inc = merge(lvl(l), inc, sel == real(l, real32))
                end do
                sel = merge(sel * 0._real32 + real(il, real32), sel, (self%own(il) < inc) .and. (self%lmask > 0.5_real32))
                call mlx_eval(sel, status=status)
            endif
            call self%traffic%called(10 * il)
            do l = 1, il - 1
                call lvl(l)%kill()
            end do
            if( status /= 0 ) exit
        end do
        if( status /= 0 )then
            message = 'the level loop failed: '//mlx_last_error()
            call sel%kill()
            call inc%kill()
            return
        endif
        allocate(labf(n,n,n), gap(self%nsupp), valid(self%nsupp))
        call mlx_to(labf, sel, status=status)
        labels = nint(labf)
        ! the Potts weight's measure: the mean gap of each voxel's best and second own costs, summed here in double
        best   = self%own(1)
        second = best * 0._real32 + huge(1._real32)
        do l = 2, self%nlab
            cur_v  = self%own(l)
            second = merge(best, merge(cur_v, second, cur_v < second), cur_v < best)
            best   = min(best, cur_v)
        end do
        oka  = second < huge(1._real32)
        gapa = max(second - best, 0._real32)
        onev = gapa * 0._real32
        ! the gaps and the own costs at the support's voxels, in mask order, gathered on the device
        if( status == 0 ) call mlx_to(gap, mlx_take(reshape(merge(gapa, onev, oka), [n*n*n]), self%supp_idx), status=status)
        onev = onev + 1._real32
        if( status == 0 ) call mlx_to(valid, mlx_take(reshape(merge(onev, onev * 0._real32, oka), [n*n*n]), self%supp_idx), &
            &status=status)
        do l = 1, self%nlab
            if( status /= 0 ) exit
            call mlx_to(own(:,l), mlx_take(reshape(self%own(l), [n*n*n]), self%supp_idx), status=status)
            if( status == 0 ) call mlx_to(raw(:,l), mlx_take(reshape(self%raw(l), [n*n*n]), self%supp_idx), status=status)
        end do
        call self%traffic%called(12 + 3 * self%nlab)
        self%fetched = self%fetched + 4_int64 * int(n, int64)**3 + int(8 + 8 * self%nlab, int64) * int(self%nsupp, int64)
        call self%traffic%add_fetched(GPU_FETCHED_VOLUMES, 4_int64 * int(n, int64)**3 + &
            &int(8 + 8 * self%nlab, int64) * int(self%nsupp, int64))
        call best%kill()
        call second%kill()
        call cur_v%kill()
        call gapa%kill()
        call oka%kill()
        call onev%kill()
        call sel%kill()
        call inc%kill()
        if( status /= 0 )then
            message = 'the level loop''s fetch failed: '//mlx_last_error()
            return
        endif
        gsum = 0._real64
        nvox = 0_int64
        do iv = 1, self%nsupp
            if( valid(iv) < 0.5_real32 ) cycle
            gsum = gsum + real(gap(iv), real64)
            nvox = nvox + 1_int64
        end do
        if( nvox > 0_int64 ) mean_gap = real(gsum / real(nvox, real64), real32)
        self%seconds(2) = self%seconds(2) + (omp_get_wtime() - t0)
        call self%traffic%add_wait(omp_get_wtime() - t0)
    end subroutine levels

    subroutine compose( self, soft, even, odd, status, message )
        class(nu_filter_device_mlx),   intent(inout) :: self
        real,                          intent(in)    :: soft(:,:,:)
        real,                          intent(out)   :: even(:,:,:), odd(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_array) :: s, lo, f, oe, oo, at, nx
        real(real64)    :: t0
        integer         :: l, n
        t0      = omp_get_wtime()
        status  = 1
        message = ''
        n = self%n
        if( .not. self%exists .or. n < 1 )then
            message = 'no bank on the device'
            return
        endif
        if( any(shape(soft) /= n) .or. any(shape(even) /= n) .or. any(shape(odd) /= n) )then
            message = 'the labels or the pair do not match the bank'
            return
        endif
        s  = mlx_from(soft)
        lo = mlx_astype(mlx_astype(s, MLX_DTYPES%int32), MLX_DTYPES%float32)
        f  = s - lo
        oe = self%cand_e(1)
        oo = self%cand_o(1)
        do l = 2, self%nlab
            at = lo == real(l, real32)
            nx = (lo + 1._real32 == real(l, real32)) .and. (f > 0._real32)
            oe = merge(self%cand_e(l), oe, at)
            oo = merge(self%cand_o(l), oo, at)
            oe = merge((1._real32 - f) * oe + f * self%cand_e(l), oe, nx)
            oo = merge((1._real32 - f) * oo + f * self%cand_o(l), oo, nx)
        end do
        call mlx_to(even, oe, status=status)
        if( status == 0 ) call mlx_to(odd, oo, status=status)
        call self%traffic%called(4 * self%nlab + 6)
        self%sent    = self%sent + 4_int64 * int(n, int64)**3
        self%fetched = self%fetched + 8_int64 * int(n, int64)**3
        call self%traffic%add_sent(GPU_SENT_VOLUMES, 4_int64 * int(n, int64)**3)
        call self%traffic%add_fetched(GPU_FETCHED_VOLUMES, 8_int64 * int(n, int64)**3)
        if( status /= 0 ) message = 'the composition failed: '//mlx_last_error()
        call s%kill()
        call lo%kill()
        call f%kill()
        call oe%kill()
        call oo%kill()
        call at%kill()
        call nx%kill()
        self%seconds(3) = self%seconds(3) + (omp_get_wtime() - t0)
        call self%traffic%add_wait(omp_get_wtime() - t0)
    end subroutine compose

    subroutine soften( self, core, fill, grow, edge, weights, soft, status, message )
        class(nu_filter_device_mlx),   intent(inout) :: self
        logical,                       intent(in)    :: core(:,:,:), fill
        integer,                       intent(in)    :: grow, edge
        real,                          intent(in)    :: weights(:)
        real,                          intent(out)   :: soft(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_array) :: field, bg, reach, nxt, away, d, d2, idx, tab, s, grew
        real(real32)    :: change(1)
        real(real64)    :: t0
        integer         :: n, round, nrounds
        logical         :: settled
        t0      = omp_get_wtime()
        status  = 1
        message = ''
        if( .not. self%exists )then
            message = 'the device was not made'
            return
        endif
        n = size(core,1)
        if( any(shape(core) /= n) .or. any(shape(soft) /= n) )then
            message = 'the field is not one cube'
            return
        endif
        if( grow < 0 .or. edge < 1 .or. max(grow, edge) > WIDEST .or. size(weights) /= edge**2 + 1 )then
            message = 'the growth, the edge or its weights are not as the passes need them'
            return
        endif
        call make_env_kernels(self, n, status)
        if( status /= 0 )then
            message = 'the envelope''s kernels cannot be made: '//mlx_last_error()
            return
        endif
        field   = mlx_from(merge(1._real32, 0._real32, core))
        nrounds = 0
        settled = .true.
        if( fill .and. .not. core(1,1,1) )then
            ! the corner's reach: rounds of the three line passes and a step to the 26 neighbours, until none is new
            settled = .false.
            bg      = 1._real32 - field
            reach   = mlx_pad(mlx_from(reshape([1._real32], [1,1,1])), [0,0,0], [n-1,n-1,n-1])
            do round = 1, REACH_ROUNDS
                nrounds = round
                call self%flood3(reach, bg, nxt, status)
                if( status /= 0 ) exit
                away = 1._real32 - nxt
                call self%near3(away, 1, 0, d, status)
                if( status /= 0 ) exit
                nxt  = bg * (1._real32 - d)
                grew = maxval(nxt - reach)
                call mlx_to(change, reshape(grew, [1]), status=status)
                if( status /= 0 ) exit
                reach = nxt
                if( change(1) <= 0._real32 )then
                    settled = .true.
                    exit
                endif
            end do
            if( status == 0 .and. settled ) field = 1._real32 - reach
        endif
        if( status == 0 .and. settled .and. grow > 0 )then
            d = (1._real32 - field) * FAR
            call self%near3(d, grow, 1, d2, status)
            if( status == 0 ) field = mlx_astype(d2 <= real(grow * grow, real32), MLX_DTYPES%float32)
        endif
        if( status == 0 .and. settled )then
            d = (1._real32 - field) * FAR
            call self%near3(d, edge, 1, d2, status)
        endif
        if( status == 0 .and. settled )then
            ! the weight at the squared distance, none beyond the edge
            idx = mlx_astype(min(d2, real(edge * edge + 1, real32)), MLX_DTYPES%int32) + 1
            tab = mlx_from([real(weights, real32), 0._real32])
            s   = merge(field, mlx_take(tab, idx), field > 0.5_real32)
            call mlx_to(soft, s, status=status)
        endif
        call self%traffic%called(30 + 12 * nrounds)
        self%sent = self%sent + 4_int64 * int(n, int64)**3
        call self%traffic%add_sent(GPU_SENT_VOLUMES, 4_int64 * int(n, int64)**3)
        if( status /= 0 )then
            message = 'the envelope''s passes failed: '//mlx_last_error()
        else if( .not. settled )then
            status  = NU_SOFTEN_UNSETTLED
            message = 'the corner''s reach did not settle in the rounds allowed'
        else
            self%fetched = self%fetched + 4_int64 * int(n, int64)**3
            call self%traffic%add_fetched(GPU_FETCHED_VOLUMES, 4_int64 * int(n, int64)**3)
        endif
        call field%kill()
        call bg%kill()
        call reach%kill()
        call nxt%kill()
        call away%kill()
        call d%kill()
        call d2%kill()
        call idx%kill()
        call tab%kill()
        call s%kill()
        call grew%kill()
        self%seconds(4) = self%seconds(4) + (omp_get_wtime() - t0)
        call self%traffic%add_wait(omp_get_wtime() - t0)
    end subroutine soften

    ! the window's least along each axis in turn: of src + t*t (sq = 1) or of src (sq = 0) over offsets up to w
    subroutine near3( self, src, w, sq, dst, status )
        class(nu_filter_device_mlx), intent(inout) :: self
        type(mlx_array),             intent(in)    :: src
        integer,                     intent(in)    :: w, sq
        type(mlx_array),             intent(out)   :: dst
        integer,                     intent(out)   :: status
        type(mlx_array), allocatable :: outs(:)
        type(mlx_array) :: cur, dims
        integer         :: ax
        status = 0
        cur    = src
        do ax = 0, 2
            dims = mlx_from([self%env_n, self%env_n, self%env_n, ax, w, sq])
            call self%near%apply([cur, dims], outs, status)
            if( status /= 0 ) exit
            cur = outs(1)
            call outs(1)%kill()
            deallocate(outs)
        end do
        if( status == 0 ) dst = cur
        call cur%kill()
        call dims%kill()
    end subroutine near3

    ! the reach src carried through the background bg along the lines of each axis in turn
    subroutine flood3( self, src, bg, dst, status )
        class(nu_filter_device_mlx), intent(inout) :: self
        type(mlx_array),             intent(in)    :: src, bg
        type(mlx_array),             intent(out)   :: dst
        integer,                     intent(out)   :: status
        type(mlx_array), allocatable :: outs(:)
        type(mlx_array) :: cur, dims
        integer         :: ax
        status = 0
        cur    = src
        do ax = 0, 2
            dims = mlx_from([self%env_n, self%env_n, self%env_n, ax])
            call self%flood%apply([cur, bg, dims], outs, status)
            if( status /= 0 ) exit
            cur = outs(1)
            call outs(1)%kill()
            deallocate(outs)
        end do
        if( status == 0 ) dst = cur
        call cur%kill()
        call dims%kill()
    end subroutine flood3

    ! the tent of radius r: two box means an axis of widths r+1, the first r/2 to the left, the second r/2 to the right.
    ! A refused kernel call returns its status and no array
    subroutine tent( self, src, r, dst, status )
        class(nu_filter_device_mlx), intent(inout) :: self
        type(mlx_array),             intent(in)    :: src
        integer,                     intent(in)    :: r
        type(mlx_array),             intent(out)   :: dst
        integer,                     intent(out)   :: status
        type(mlx_array), allocatable :: outs(:)
        type(mlx_array) :: cur, dims
        integer         :: step, ax, le, re
        status = 0
        cur    = src
        ! the six passes: an axis's two box means, one after the other
        do step = 0, 5
            ax = step / 2
            le = r / 2
            re = r - le
            if( mod(step, 2) == 1 )then
                le = r - r / 2
                re = r / 2
            endif
            dims = mlx_from([self%n, self%n, self%n, ax, le, re])
            call self%box%apply([cur, dims], outs, status)
            if( status /= 0 ) exit
            cur = outs(1)
            call outs(1)%kill()
            deallocate(outs)
        end do
        if( status == 0 ) dst = cur
        call cur%kill()
        call dims%kill()
    end subroutine tent

    ! a cost smoothed at the radius of lp_radius pixels and divided by the support's tent: cap where the norm
    ! vanishes, huge outside the support. A refused kernel call returns its status and no array
    subroutine smooth( self, raw, r, out, status )
        class(nu_filter_device_mlx), intent(inout) :: self
        type(mlx_array),             intent(in)    :: raw
        real(real32),                intent(in)    :: r
        type(mlx_array),             intent(out)   :: out
        integer,                     intent(out)   :: status
        type(mlx_array) :: d, nrm, q
        call self%tent(raw, nint(r), d, status)
        if( status == 0 ) call self%tent(self%lmask, nint(r), nrm, status)
        if( status == 0 )then
            q   = min(max(d / max(nrm, TINY), 0._real32), self%cap)
            q   = merge(q, mlx_from(self%cap) + 0._real32 * q, mlx_isfinite(q) .and. (nrm > TINY))
            out = merge(q, mlx_from(huge(1._real32)) + 0._real32 * q, self%lmask > 0.5_real32)
        endif
        call d%kill()
        call nrm%kill()
        call q%kill()
    end subroutine smooth

    subroutine make_box_kernel( self, n, status )
        class(nu_filter_device_mlx), intent(inout) :: self
        integer,                     intent(in)    :: n
        integer,                     intent(out)   :: status
        type(mlx_custom_kernel_spec) :: spec
        status = 0
        if( self%box_n == n ) return
        call self%box%kill()
        self%box_n         = 0
        spec%name          = 'simple_nu_box'
        spec%source        = BOX_BODY
        spec%cuda_source   = BOX_BODY
        spec%header        = GPU_KERNEL_PLAIN
        spec%input_names   = [character(len=4) :: 'src', 'dims']
        spec%output_names  = [character(len=4) :: 'dst']
        spec%grid          = [THREADGROUP * ((n * n * n + THREADGROUP - 1) / THREADGROUP), 1, 1]
        spec%threadgroup   = [THREADGROUP, 1, 1]
        spec%output_shapes = [n, n, n]
        spec%output_ranks  = [3]
        spec%output_dtypes = [MLX_DTYPES%float32]
        call self%box%new(spec, status=status)
        call self%traffic%called(1)
        if( status == 0 ) self%box_n = n
    end subroutine make_box_kernel

    ! the envelope's two kernels for box n, made again only when the box changes
    subroutine make_env_kernels( self, n, status )
        class(nu_filter_device_mlx), intent(inout) :: self
        integer,                     intent(in)    :: n
        integer,                     intent(out)   :: status
        type(mlx_custom_kernel_spec) :: near_spec, flood_spec
        status = 0
        if( self%env_n == n ) return
        call self%near%kill()
        call self%flood%kill()
        self%env_n               = 0
        near_spec%name           = 'simple_nu_near'
        near_spec%source         = NEAR_BODY
        near_spec%cuda_source    = NEAR_BODY
        near_spec%header         = GPU_KERNEL_PLAIN
        near_spec%input_names    = [character(len=4) :: 'src', 'dims']
        near_spec%output_names   = [character(len=4) :: 'dst']
        near_spec%grid           = [THREADGROUP * ((n * n * n + THREADGROUP - 1) / THREADGROUP), 1, 1]
        near_spec%threadgroup    = [THREADGROUP, 1, 1]
        near_spec%output_shapes  = [n, n, n]
        near_spec%output_ranks   = [3]
        near_spec%output_dtypes  = [MLX_DTYPES%float32]
        call self%near%new(near_spec, status=status)
        if( status /= 0 ) return
        flood_spec%name          = 'simple_nu_flood'
        flood_spec%source        = FLOOD_BODY
        flood_spec%cuda_source   = FLOOD_BODY
        flood_spec%header        = GPU_KERNEL_PLAIN
        flood_spec%input_names   = [character(len=4) :: 'src', 'bg', 'dims']
        flood_spec%output_names  = [character(len=4) :: 'dst']
        flood_spec%grid          = [THREADGROUP * ((n * n + THREADGROUP - 1) / THREADGROUP), 1, 1]
        flood_spec%threadgroup   = [THREADGROUP, 1, 1]
        flood_spec%output_shapes = [n, n, n]
        flood_spec%output_ranks  = [3]
        flood_spec%output_dtypes = [MLX_DTYPES%float32]
        call self%flood%new(flood_spec, status=status)
        call self%traffic%called(2)
        if( status == 0 ) self%env_n = n
    end subroutine make_env_kernels

    function describe( self ) result( line )
        class(nu_filter_device_mlx), intent(in) :: self
        character(len=:), allocatable :: line
        character(len=256) :: buf
        if( .not. self%exists )then
            line = 'MLX nonuniform filter device, not made'
            return
        endif
        write(buf,'(I0,A,I0,A,I0,A,F0.3,A,F0.3,A,F0.3,A,F0.3,A)') self%nbanks, ' bank(s), ', self%sent, ' bytes sent, ', &
            &self%fetched, ' fetched; bank ', self%seconds(1), ' s, levels ', self%seconds(2), ' s, composition ', &
            &self%seconds(3), ' s, envelope passes ', self%seconds(4), ' s'
        line = 'MLX nonuniform filter device, '//trim(buf)
    end function describe

    subroutine release_bank( self )
        class(nu_filter_device_mlx), intent(inout) :: self
        integer :: l
        do l = 1, NU_DEVICE_LABELS
            call self%cand_e(l)%kill()
            call self%cand_o(l)%kill()
            call self%raw(l)%kill()
            call self%own(l)%kill()
        end do
        call self%lmask%kill()
        call self%supp_idx%kill()
        self%nsupp = 0
        if( allocated(self%radii)   ) deallocate(self%radii)
        if( allocated(self%support) ) deallocate(self%support)
        self%n    = 0
        self%nlab = 0
    end subroutine release_bank

    ! Releases everything the device holds and the buffers of its step, and notes MLX's peak and active memory
    subroutine kill( self )
        class(nu_filter_device_mlx), intent(inout) :: self
        call self%release_bank
        call self%box%kill()
        self%box_n = 0
        call self%near%kill()
        call self%flood%kill()
        self%env_n = 0
        if( self%exists )then
            call release_gpu_buffers()
            call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory())
            call self%traffic%called(3)
        endif
        self%traffic => null()
        self%largest =  -1_int64
        self%sent    =  0_int64
        self%fetched =  0_int64
        self%nbanks  =  0
        self%seconds =  0._real64
        self%exists  =  .false.
    end subroutine kill

end module simple_nu_filter_device_mlx
