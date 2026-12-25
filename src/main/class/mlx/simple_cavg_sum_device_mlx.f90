!@descr: the class sums on the GPU through mlx-fortran: a thread a stored point of a class's half sum gathers the samples whose window reaches it
! The planes' weighted values are made on the device from the observations. A stored point sums, over the poses of
! its class and half, the samples whose three-tap window holds one of the lattice points stored there: itself, its
! mate, and the points the box's period folds onto them. The sums stay on the device from the open to the fetch.
module simple_cavg_sum_device_mlx
use, intrinsic :: iso_fortran_env, only: real32, real64, int64
use omp_lib,                       only: omp_get_wtime
use mlxf,                          only: mlx_array, mlx_custom_kernel, mlx_custom_kernel_spec, mlx_from, mlx_to, mlx_eval,&
    &mlx_async_eval, mlx_last_error, mlx_default_device, mlx_peak_memory, mlx_active_memory,&
    &mlx_cache_memory, MLX_DTYPES, MLX_DEVICES
use simple_gpu_array_device,       only: gpu_array
use simple_gpu_array_mlx,          only: held_array
use simple_gpu_kernel_text,        only: GPU_KERNEL_PLAIN
use simple_gpu_kb_window,          only: kb_window_fit, GPU_KB_TAP
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_POSES, GPU_SENT_PLANES, GPU_FETCHED_CLASS_SUMS
use simple_cavg_sum_device,        only: cavg_sum_device, cavg_sum_setup, cavg_sum_resident_bytes, cavg_sum_fit,&
    &CSUM_NPLANE, CSUM_NPOSE, CSUM_PL_HALF, CSUM_PS_PLANE, CSUM_PS_SLOT
implicit none

public :: cavg_sum_device_mlx
private

character(len=1), parameter :: NL         = achar(10)
integer,          parameter :: NPL        = CSUM_NPLANE
integer,          parameter :: NPS        = CSUM_NPOSE
integer,          parameter :: NFLIGHT    = 3 ! batches queued at most before one is waited for
integer,          parameter :: EDGE_STRIP = 3 ! the pixels of an image's edge whose mean fills its padding

! y the transforms (N/2+1, N, planes) of images in their box, tab (2, N/2+1, N): out (planes) three times the mean
! of each image's edge, the sum of the transform against the table
character(len=*), parameter :: EDGE_SRC = &
    &'const int N = dims[0], NT = (N/2 + 1)*N;'//NL// &
    &'const int b = int(thread_position_in_grid.x);'//NL// &
    &'if (b >= dims[1]) return;'//NL// &
    &'const device float* Y = (const device float*)y + 2*size_t(NT)*size_t(b);'//NL// &
    &'float s = 0.0f, e = 0.0f;'//NL// &
    &'for (int i = 0; i < NT; ++i) {'//NL// &
    &'  const float v = (Y[2*i]*tab[2*i] + Y[2*i+1]*tab[2*i+1]) - e;'//NL// &
    &'  const float t = s + v;'//NL// &
    &'  e = (t - s) - v;'//NL// &
    &'  s = t;'//NL// &
    &'}'//NL// &
    &'out[b] = s;'//NL

! y as above; lut (4, 2R+1, R+1, 2) with k first, then h, then the half; pl (NPL, planes); edge (planes): out
! (3, 2R+1, R+1, planes) with k first, the weighted value and the squared transfer's weight of every sample with h
! from 0. The sample at the origin holds the edge's term
character(len=*), parameter :: PLANES_SRC = &
    &'const int R = dims[0], NK = 2*R + 1, NH = R + 1, NR = NK*NH, N = 2*R;'//NL// &
    &'const int i = int(thread_position_in_grid.x), r = i % NR, ip = i / NR, h = r / NK, k = r % NK - R;'//NL// &
    &'if (ip >= dims[1]) return;'//NL// &
    &'const device float* q = pl + NPL*ip;'//NL// &
    &'const device float* L = lut + 4*(r + NR*int(q[10]));'//NL// &
    &'float ox = 0.0f, oy = 0.0f, oz = 0.0f;'//NL// &
    &'if (L[2] != 0.0f || L[3] != 0.0f) {'//NL// &
    &'  const size_t at = size_t(h) + size_t(NH)*(size_t(k < 0 ? k + N : k) + size_t(N)*size_t(ip));'//NL// &
    &'  const device float* Y = (const device float*)y;'//NL// &
    &'  float yr = Y[2*at], yi = Y[2*at + 1];'//NL// &
    &'  if ((h + k) & 1) { yr = -yr; yi = -yi; }'//NL// &
    &'  if (h == 0 && k == 0) yr += edge[ip];'//NL// &
    &'  float c = 1.0f;'//NL// &
    &'  if (q[9] > 0.5f) {'//NL// &
    &'    const float ct = K_COS(2.0f*(L[1] - q[6]));'//NL// &
    &'    const float df = 0.5f*(q[4] + ct*q[5]);'//NL// &
    &'    c = K_SIN(3.14159265358979f*q[2]*L[0]*(df - q[3]*L[0]) + q[7] + q[8]);'//NL// &
    &'    if (q[9] > 1.5f) c = K_ABS(c);'//NL// &
    &'  }'//NL// &
    &'  const float a = float(h)*q[0] + float(k)*q[1], ca = K_COS(a), sa = K_SIN(a);'//NL// &
    &'  const float s = c*L[2];'//NL// &
    &'  ox = s*(ca*yr + sa*yi); oy = s*(ca*yi - sa*yr); oz = c*c*L[3];'//NL// &
    &'}'//NL// &
    &'out[3*size_t(i)] = ox; out[3*size_t(i)+1] = oy; out[3*size_t(i)+2] = oz;'//NL

! acc, out (3, NPT, slots), a slot a class's half and NPT = (N/2+1) N its stored points (h from 0, k from 0 then the
! negative ones); pv the planes' values; ps (NPS, poses) in slot order, slot c's from first[c] to first[c+1]; w3 the
! window's fit. A sample (h,k) of a pose lies at its turn (h cos - k sin, h sin + k cos) and reaches the three
! lattice points about it on either axis. A point with negative h is stored at its mate, conjugated. The turn is
! rounded as the host's accumulation rounds it (the product of k fused into the sum): a sample that lies half-way
! between two lattice points must take the host's side
character(len=*), parameter :: GATHER_SRC = &
    &'const int N = dims[0], R = N/2, NH = R + 1, NPT = NH*N, NK = 2*R + 1;'//NL// &
    &'const int i = int(thread_position_in_grid.x), p = i % NPT, c = i / NPT;'//NL// &
    &'if (c >= dims[1]) return;'//NL// &
    &'const int ph = p % NH, pk = p / NH;'//NL// &
    &'const int q0 = first[c], q1 = first[c + 1];'//NL// &
    &'float sumx = 0.0f, sumy = 0.0f, sumz = 0.0f;'//NL// &
    &'for (int m = 0; m < 2 && q1 > q0; ++m) {'//NL// &
    &'  if (m == 1 && ph == 0) break;'//NL// &
    &'  const int hh = m == 0 ? ph : -ph;'//NL// &
    &'  const int kq = m == 0 ? (pk < R ? pk : pk - N) : (pk <= R ? -pk : N - pk);'//NL// &
    &'  for (int ah = 0; ah < 2; ++ah) {'//NL// &
    &'    int tx = hh;'//NL// &
    &'    if (ah == 1) { if (hh == -R) tx = R + 1; else if (hh == R) tx = -R - 1; else break; }'//NL// &
    &'    for (int ak = 0; ak < 2; ++ak) {'//NL// &
    &'      int ty = kq;'//NL// &
    &'      if (ak == 1) { if (kq == -R) ty = R; else if (kq == 1 - R) ty = R + 1; else if (kq == R - 1) ty = -R - 1; else break; }'//NL// &
    &'      const float cj = tx < 0 ? -1.0f : 1.0f;'//NL// &
    &'      const float fx = float(tx), fy = float(ty);'//NL// &
    &'      for (int q = q0; q < q1; ++q) {'//NL// &
    &'        const device float* z = ps + NPS*q;'//NL// &
    &'        const float co = z[2], si = z[3], wq = z[4];'//NL// &
    &'        const int ip = int(z[0]);'//NL// &
    &'        const int hc = int(K_ROUND(fx*co + fy*si)), kc = int(K_ROUND(fy*co - fx*si));'//NL// &
    &'        const int h1 = min(R, hc + 2), k1 = min(R, kc + 2);'//NL// &
    &'        for (int h = max(0, hc - 2); h <= h1; ++h) {'//NL// &
    &'          for (int k = max(-R, kc - 2); k <= k1; ++k) {'//NL// &
    &'            const float hx = float(h)*co, hy = float(h)*si;'//NL// &
    &'            const float lx = K_FMA(float(k), -si, hx), ly = K_FMA(float(k), co, hy);'//NL// &
    &'            const float ix = K_ROUND(lx), iy = K_ROUND(ly);'//NL// &
    &'            const float jx = fx - ix, jy = fy - iy;'//NL// &
    &'            if (K_ABS(jx) > 1.5f || K_ABS(jy) > 1.5f) continue;'//NL// &
    &'            const float g = wq*kb_tap(w3, jx, lx - ix)*kb_tap(w3, jy, ly - iy);'//NL// &
    &'            const device float* P = pv + 3*(size_t(k + R) + size_t(NK)*(size_t(h) + size_t(NH)*size_t(ip)));'//NL// &
    &'            sumx += g*P[0]; sumy += g*cj*P[1]; sumz += g*P[2];'//NL// &
    &'          }'//NL// &
    &'        }'//NL// &
    &'      }'//NL// &
    &'    }'//NL// &
    &'  }'//NL// &
    &'}'//NL// &
    &'const size_t at = 3*size_t(i);'//NL// &
    &'out[at] = acc[at] + sumx; out[at+1] = acc[at+1] + sumy; out[at+2] = acc[at+2] + sumz;'//NL

character(len=*), parameter :: GATHER_HELP = GPU_KERNEL_PLAIN//GPU_KB_TAP

type, extends(cavg_sum_device) :: cavg_sum_device_mlx
    private
    type(gpu_budget),  pointer :: budget  => null()
    type(gpu_traffic), pointer :: traffic => null()
    type(mlx_array)            :: grid, mw3, mlut, mtab
    type(mlx_custom_kernel)    :: kgather
    integer(int64)             :: resident = 0_int64
    integer                    :: box = 0, ncls = 0, npt = 0, npending = 0, nbatch = 0, nflight = 1
    logical                    :: l_fill = .true.
    logical                    :: exists = .false., opened = .false.
  contains
    procedure          :: new
    procedure          :: open
    procedure          :: add
    procedure          :: add_held
    procedure          :: fetch
    procedure          :: describe
    procedure          :: kill
    procedure, private :: add_array
    procedure, private :: drop
end type cavg_sum_device_mlx

contains

    logical function failed( st, what, status, message )
        integer,                       intent(in)    :: st
        character(len=*),              intent(in)    :: what
        integer,                       intent(inout) :: status
        character(len=:), allocatable, intent(inout) :: message
        failed = st /= 0
        if( failed .and. status == 0 )then
            status  = st
            message = what//': '//mlx_last_error()
        endif
    end function failed

    ! takes the GPU as MLX's default device for this process; status 0, or the library's message
    subroutine new( self, budget, traffic, status, message )
        class(cavg_sum_device_mlx),     intent(inout) :: self
        type(gpu_budget),  target,      intent(inout) :: budget
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        call self%kill
        message = ''
        self%budget  => budget
        self%traffic => traffic
        ! the step's session holds the GPU as the default device; without it the kernels would not run there
        call traffic%called(1)
        if( mlx_default_device() /= MLX_DEVICES%gpu )then
            status  = 1
            message = 'no GPU session holds the GPU'
            call self%kill
            return
        endif
        status = 0
        self%exists = .true.
    end subroutine new

    subroutine open( self, setup, status, message )
        class(cavg_sum_device_mlx),    intent(inout) :: self
        type(cavg_sum_setup),          intent(in)    :: setup
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_custom_kernel_spec) :: s
        real(real32), allocatable :: zero(:,:,:), tab(:,:,:)
        real(real32)       :: w3(16)
        integer(int64)     :: need, room, work
        character(len=160) :: bytes_msg
        integer            :: n, r, nslots, st
        logical            :: l_fits
        status  = 0
        message = ''
        if( .not. self%exists )then
            status  = 1
            message = 'the device was not made'
            return
        endif
        call self%drop
        n = setup%box
        r = n / 2
        if( setup%ncls < 1 .or. n < 4 .or. mod(n, 2) /= 0 .or. .not. allocated(setup%lut) )then
            status  = 1
            message = 'the class sums take classes of an even box with the samples'' table'
            return
        endif
        if( size(setup%lut,1) /= 4 .or. size(setup%lut,2) /= 2*r + 1 .or. size(setup%lut,3) /= r + 1 .or. size(setup%lut,4) /= 2 )then
            status  = 1
            message = 'the samples'' table does not have the classes'' box'
            return
        endif
        if( setup%nbatch < 1 )then
            status  = 1
            message = 'the class sums take the most planes a batch hands'
            return
        endif
        ! a batch's work within the work share, and no more batches waiting than fit there
        call cavg_sum_fit(setup%ncls, n, setup%nbatch, self%budget%work_bytes(), l_fits, work)
        if( .not. l_fits )then
            status  = 1
            write(bytes_msg,'(a,i0,a,i0,a,i0)') 'a batch of ', setup%nbatch, ' planes of the class sums needs ', work,&
                &' bytes against a work share of ', self%budget%work_bytes()
            message = trim(bytes_msg)
            return
        endif
        self%nflight = NFLIGHT
        if( self%budget%work_bytes() >= 0_int64 ) self%nflight = int(max(1_int64, min(int(NFLIGHT, int64), self%budget%work_bytes() / work)))
        ! the sums stay from here to the fetch: beside what is resident and a batch's work
        need = cavg_sum_resident_bytes(setup%ncls, n)
        room = self%budget%share_bytes() - self%budget%resident_bytes() - work
        if( need > room )then
            status  = 1
            write(bytes_msg,'(a,i0,a,i0)') 'the class sums need ', need, ' bytes resident against a room of ', room
            message = trim(bytes_msg)
            return
        endif
        self%nbatch = setup%nbatch
        self%box    = n
        self%ncls   = setup%ncls
        self%npt    = (r + 1) * n
        self%l_fill = setup%l_fill
        nslots      = 2 * setup%ncls
        call kb_window_fit(w3)
        call edge_table(n, tab)
        allocate(zero(3,self%npt,nslots), source=0._real32)
        self%grid = mlx_from(zero)
        self%mw3  = mlx_from(w3)
        self%mlut = mlx_from(setup%lut)
        self%mtab = mlx_from(tab)
        call self%traffic%called(4)
        call self%budget%hold_resident(need)
        self%resident = need
        self%npending = 0
        self%opened   = .true.
        s = mlx_custom_kernel_spec()
        s%name               = 'simple_cavg_gather'
        s%source             = GATHER_SRC
        s%cuda_source        = GATHER_SRC
        s%header             = GATHER_HELP
        s%input_names        = [character(len=5) :: 'acc', 'pv', 'ps', 'first', 'w3', 'dims']
        s%output_names       = [character(len=3) :: 'out']
        s%grid               = [256 * ((self%npt * nslots + 255) / 256), 1, 1]
        s%threadgroup        = [256, 1, 1]
        s%output_shapes      = [3, self%npt, nslots]
        s%output_ranks       = [3]
        s%output_dtypes      = [MLX_DTYPES%float32]
        s%template_int_names = [character(len=3) :: 'NPS']
        s%template_ints      = [NPS]
        call self%kgather%new(s, status=st)
        if( failed(st, 'the class sums'' kernel', status, message) ) return
        call self%traffic%called(1)
    end subroutine open

    subroutine add( self, nplanes, y, edge, pl, np, ps, status, message )
        class(cavg_sum_device_mlx),    intent(inout) :: self
        integer,                       intent(in)    :: nplanes, np
        complex,                       intent(in)    :: y(:,:,:)
        real,                          intent(in)    :: edge(:), pl(:,:), ps(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real(real32), allocatable :: yr(:,:,:,:), e3(:)
        type(mlx_array) :: my, me
        integer         :: ib, k, n
        status  = 0
        message = ''
        if( np < 1 ) return
        n = self%box
        if( .not. self%opened .or. size(y,1) /= n/2 + 1 .or. size(y,2) /= n .or. size(y,3) < nplanes .or. size(edge) < nplanes )then
            status  = 1
            message = 'the planes do not have the open sums'' shape'
            return
        endif
        allocate(yr(2,n/2+1,n,max(2,nplanes)), source=0._real32)
        allocate(e3(max(8,nplanes)), source=0._real32)
        !$omp parallel do default(shared) private(ib,k) schedule(static) proc_bind(close)
        do ib = 1, nplanes
            do k = 1, n
                yr(1,:,k,ib) = real(y(:,k,ib))
                yr(2,:,k,ib) = aimag(y(:,k,ib))
            enddo
        enddo
        !$omp end parallel do
        if( self%l_fill ) e3(1:nplanes) = 3. * edge(1:nplanes)
        my = mlx_from(yr)
        me = mlx_from(e3)
        call self%traffic%called(2)
        call self%traffic%add_sent(GPU_SENT_PLANES, int(8 * (n/2 + 1) * n + 4, int64) * int(nplanes, int64))
        call self%add_array(my, me, .true., nplanes, pl, np, ps, status, message)
        call my%kill()
        call me%kill()
    end subroutine add

    subroutine add_held( self, obs, box, nplanes, pl, np, ps, status, message )
        class(cavg_sum_device_mlx),    intent(inout) :: self
        class(gpu_array),              intent(in)    :: obs
        integer,                       intent(in)    :: box, nplanes, np
        real,                          intent(in)    :: pl(:,:), ps(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_array) :: my, none
        logical         :: ok
        status  = 0
        message = ''
        if( np < 1 ) return
        call held_array(obs, my, ok)
        if( .not. ok .or. .not. self%opened .or. box /= self%box .or. nplanes > obs%count )then
            status  = 1
            message = 'the holder is not a batch of observations of the open sums'' box'
            return
        endif
        call self%add_array(my, none, .false., nplanes, pl, np, ps, status, message)
        call my%kill()
    end subroutine add_held

    ! The poses of nplanes planes on the device: l_edge, their edges' terms are edge; otherwise they are taken from
    ! the planes where the pass's images were padded with them
    subroutine add_array( self, my, edge, l_edge, nplanes, pl, np, ps, status, message )
        class(cavg_sum_device_mlx),    intent(inout) :: self
        type(mlx_array),               intent(in)    :: my, edge
        logical,                       intent(in)    :: l_edge
        integer,                       intent(in)    :: nplanes, np
        real,                          intent(in)    :: pl(:,:), ps(:,:)
        integer,                       intent(inout) :: status
        character(len=:), allocatable, intent(inout) :: message
        type(mlx_custom_kernel)      :: kplanes, kedge
        type(mlx_custom_kernel_spec) :: s
        type(mlx_array), allocatable :: a(:), b(:), e(:)
        type(mlx_array) :: mpl, mps, mfirst, dp, dg, de, me
        real(real32), allocatable :: plb(:,:), psb(:,:), zero(:)
        integer,      allocatable :: first(:), at(:)
        integer :: n, r, nslots, nb, ip, c, i, st
        n      = self%box
        r      = n / 2
        nslots = 2 * self%ncls
        if( size(pl,1) /= NPL .or. size(pl,2) < nplanes .or. size(ps,1) /= NPS .or. size(ps,2) < np .or. nplanes < 1 )then
            status  = 1
            message = 'the planes and the poses do not have their numbers'
            return
        endif
        if( nplanes > self%nbatch )then
            status  = 1
            message = 'a batch of more planes than the sums were opened for'
            return
        endif
        ! the poses in the order of their slots; a pose of another half than its plane's, or of no plane or slot, refuses
        allocate(first(0:max(7,nslots)), source=0)
        do i = 1, np
            ip = nint(ps(CSUM_PS_PLANE,i))
            c  = nint(ps(CSUM_PS_SLOT,i))
            if( ip < 0 .or. ip >= nplanes .or. c < 0 .or. c >= nslots )then
                status = 1
            else if( mod(c, 2) /= nint(pl(CSUM_PL_HALF,ip+1)) )then
                status = 1
            else
                first(c+1) = first(c+1) + 1
            endif
        enddo
        if( status /= 0 )then
            message = 'a pose names no plane or no sum of its plane''s half'
            return
        endif
        do c = 1, nslots
            first(c) = first(c) + first(c-1)
        enddo
        at = first(0:nslots-1)
        allocate(psb(NPS,max(2,np)), source=0._real32)
        do i = 1, np
            c        = nint(ps(CSUM_PS_SLOT,i))
            at(c+1)  = at(c+1) + 1
            psb(:,at(c+1)) = ps(:,i)
        enddo
        nb = max(8, nplanes)
        allocate(plb(NPL,nb), source=0._real32)
        plb(:,1:nplanes) = pl(:,1:nplanes)
        mpl    = mlx_from(plb)
        mps    = mlx_from(psb)
        mfirst = mlx_from(first)
        dp     = mlx_from([r, nplanes, 0, 0, 0, 0, 0, 0])
        dg     = mlx_from([n, nslots, 0, 0, 0, 0, 0, 0])
        call self%traffic%add_sent(GPU_SENT_POSES, 4_int64 * (int(NPL, int64) * int(nplanes, int64) + int(NPS, int64) * int(np, int64)&
            &+ int(nslots + 1, int64)))
        ! the edges' terms: handed over, taken from the planes, or none
        if( l_edge )then
            me = edge
        else if( self%l_fill )then
            de = mlx_from([n, nplanes, 0, 0, 0, 0, 0, 0])
            s  = mlx_custom_kernel_spec()
            s%name          = 'simple_cavg_edge'
            s%source        = EDGE_SRC
            s%cuda_source   = EDGE_SRC
            s%header        = GPU_KERNEL_PLAIN
            s%input_names   = [character(len=4) :: 'y', 'tab', 'dims']
            s%output_names  = [character(len=3) :: 'out']
            s%grid          = [256 * ((nb + 255) / 256), 1, 1]
            s%threadgroup   = [256, 1, 1]
            s%output_shapes = [256 * ((nb + 255) / 256)]
            s%output_ranks  = [1]
            s%output_dtypes = [MLX_DTYPES%float32]
            call kedge%new(s, status=st)
            if( failed(st, 'the edges'' kernel', status, message) ) return
            call kedge%apply([my, self%mtab, de], e, st)
            if( failed(st, 'the edges'' means', status, message) ) return
            me = e(1)
            call e(1)%kill()
            call de%kill()
            call kedge%kill()
            call self%traffic%called(3)
        else
            allocate(zero(nb), source=0._real32)
            me = mlx_from(zero)
            call self%traffic%called(1)
        endif
        s = mlx_custom_kernel_spec()
        s%name               = 'simple_cavg_planes'
        s%source             = PLANES_SRC
        s%cuda_source        = PLANES_SRC
        s%header             = GPU_KERNEL_PLAIN
        s%input_names        = [character(len=4) :: 'y', 'lut', 'pl', 'edge', 'dims']
        s%output_names       = [character(len=3) :: 'out']
        s%grid               = [256 * ((nb*(2*r+1)*(r+1) + 255) / 256), 1, 1]
        s%threadgroup        = [256, 1, 1]
        s%output_shapes      = [3, 2*r+1, r+1, nb]
        s%output_ranks       = [4]
        s%output_dtypes      = [MLX_DTYPES%float32]
        s%template_int_names = [character(len=3) :: 'NPL']
        s%template_ints      = [NPL]
        call kplanes%new(s, status=st)
        if( failed(st, 'the planes'' kernel', status, message) ) return
        call kplanes%apply([my, self%mlut, mpl, me, dp], b, st)
        if( failed(st, 'the planes'' values', status, message) ) return
        call self%kgather%apply([self%grid, b(1), mps, mfirst, self%mw3, dg], a, st)
        if( failed(st, 'the class sums', status, message) ) return
        call self%grid%kill()
        self%grid = a(1)
        call a(1)%kill()
        call b(1)%kill()
        call me%kill()
        call mpl%kill()
        call mps%kill()
        call mfirst%kill()
        call dp%kill()
        call dg%kill()
        call kplanes%kill()
        call mlx_async_eval(self%grid, status=st)
        if( failed(st, 'the class sums'' evaluation', status, message) ) return
        call self%traffic%called(9)
        ! a batch's planes stay on the device until it is done: no more than a few wait
        self%npending = self%npending + 1
        if( self%npending >= self%nflight )then
            call mlx_eval([self%grid], status=st)
            if( failed(st, 'the class sums'' evaluation', status, message) ) return
            call self%traffic%called(1)
            self%npending = 0
        endif
    end subroutine add_array

    subroutine fetch( self, sums, status, message )
        class(cavg_sum_device_mlx),    intent(inout) :: self
        real,                          intent(out)   :: sums(:,:,:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real(real32), allocatable :: flat(:,:,:)
        real(real64) :: t0
        integer      :: st, n, icls, ih, k, c
        status  = 0
        message = ''
        n = self%box
        if( .not. self%opened )then
            status  = 1
            message = 'no sums are open'
            return
        endif
        if( size(sums,1) /= 3 .or. size(sums,2) /= n/2 + 1 .or. size(sums,3) /= n .or. size(sums,4) /= 2 .or. size(sums,5) /= self%ncls )then
            status  = 1
            message = 'the sums have another shape than the open ones'
            return
        endif
        allocate(flat(3,self%npt,2*self%ncls))
        t0 = omp_get_wtime()
        call mlx_to(flat, self%grid, status=st)
        if( failed(st, 'the class sums'' fetch', status, message) ) return
        ! the fetch evaluates what the batches left queued, then copies: one wait
        call self%traffic%add_wait(omp_get_wtime() - t0)
        call self%traffic%called(1)
        call self%traffic%add_fetched(GPU_FETCHED_CLASS_SUMS, 12_int64 * int(self%npt, int64) * int(2*self%ncls, int64))
        call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
        !$omp parallel do default(shared) private(icls,ih,k,c) schedule(static) proc_bind(close)
        do icls = 1, self%ncls
            do ih = 1, 2
                c = 2*(icls - 1) + ih
                do k = 1, n
                    sums(:,:,k,ih,icls) = flat(:,(k-1)*(n/2+1)+1:k*(n/2+1),c)
                enddo
            enddo
        enddo
        !$omp end parallel do
        call self%drop
    end subroutine fetch

    function describe( self ) result( line )
        class(cavg_sum_device_mlx), intent(in) :: self
        character(len=:), allocatable :: line
        character(len=160) :: buf
        write(buf,'(a,i0,a,i0,a,i0,a)') 'MLX class-sum device, ', self%ncls, ' classes of ', self%box, ' pixels, ', self%resident,&
            &' bytes resident'
        line = trim(buf)
    end function describe

    ! releases the open sums
    subroutine drop( self )
        class(cavg_sum_device_mlx), intent(inout) :: self
        if( .not. self%opened ) return
        call self%grid%kill()
        call self%mw3%kill()
        call self%mlut%kill()
        call self%mtab%kill()
        call self%kgather%kill()
        if( associated(self%budget) .and. self%resident > 0_int64 ) call self%budget%hold_resident(-self%resident)
        self%resident = 0_int64
        self%opened   = .false.
    end subroutine drop

    subroutine kill( self )
        class(cavg_sum_device_mlx), intent(inout) :: self
        call self%drop
        self%budget  => null()
        self%traffic => null()
        self%exists  = .false.
    end subroutine kill

    ! The table the transform of an image of n pixels a side (in its box, its first pixel at the origin) is summed
    ! against for three times the mean of its edge of EDGE_STRIP pixels: tab (2, n/2+1, n), a row's mate counted in
    pure subroutine edge_table( n, tab )
        integer,                   intent(in)  :: n
        real(real32), allocatable, intent(out) :: tab(:,:,:)
        complex(real64) :: inner(0:n-1), t
        real(real64)    :: twopi, scale
        integer         :: h, k, i
        twopi = 2.d0 * acos(-1.d0)
        do h = 0, n - 1
            inner(h) = (0.d0, 0.d0)
            do i = EDGE_STRIP, n - 1 - EDGE_STRIP
                inner(h) = inner(h) + exp(cmplx(0.d0, twopi * real(h, real64) * real(i, real64) / real(n, real64), kind=real64))
            enddo
        enddo
        scale = 3.d0 / real(4 * EDGE_STRIP * n - 4 * EDGE_STRIP * EDGE_STRIP, real64)
        allocate(tab(2,n/2+1,n))
        do k = 0, n - 1
            do h = 0, n / 2
                t = -inner(h) * inner(k)
                if( h == 0 .and. k == 0 ) t = t + real(n, real64)**2
                if( h > 0 .and. h < n / 2 ) t = 2.d0 * t
                tab(1,h+1,k+1) = real( scale * real(t),  real32)
                tab(2,h+1,k+1) = real(-scale * aimag(t), real32)
            enddo
        enddo
    end subroutine edge_table

end module simple_cavg_sum_device_mlx
