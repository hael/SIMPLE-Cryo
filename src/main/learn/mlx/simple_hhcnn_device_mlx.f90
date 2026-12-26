!@descr: the students' network on the GPU as the library's array operations: the weights held there, a batch's forward pass, its gradient and an optimiser's step
! The blocks are convolutions of the two real planes of a complex map (the half ring wrapped by hand with its
! conjugate sign, the rings padded with zeros), the modulus gate and the mean over ring pairs; the readout is a
! chain of contractions down to every class's score at every rotation. A batch crosses in tiles the budget admits.
! Training differentiates the same graph through the library and steps the weights and their moments on the card.
module simple_hhcnn_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real32, real64
use omp_lib,                       only: omp_get_wtime
use mlxf,                          only: mlx_array, mlx_function, mlx_grad_function, mlx_value_and_grad, mlx_vjp, mlx_conv_spec, mlx_conv2d,&
    &mlx_einsum, mlx_slice, mlx_concatenate, mlx_stack, mlx_permute, mlx_take, mlx_logsumexp, mlx_take_along_dim, mlx_ones_like,&
    &mlx_zeros_like, mlx_from_checked, mlx_to, mlx_eval, mlx_last_error, mlx_default_device, mlx_peak_memory, mlx_reset_peak_memory,&
    &mlx_active_memory, mlx_cache_memory, MLX_DEVICES, sum, sqrt, max, maxval, maxloc, merge, reshape, transpose, matmul
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_device,             only: gpu_session
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_WEIGHTS, GPU_SENT_FEATURES, GPU_FETCHED_LOGITS, GPU_FETCHED_WEIGHTS
use simple_hhcnn_device,           only: hhcnn_device, hhcnn_net_shape, hhcnn_net_weights, hhcnn_weight_bytes, hhcnn_forward_bytes,&
    &hhcnn_largest_bytes, hhcnn_forward_tile, hhcnn_even_tile, hhcnn_train_bytes, hhcnn_train_tile, HHCNN_NBLK
implicit none

public :: hhcnn_device_mlx
private

integer(int64), parameter :: FLOAT_BYTES = 4_int64
real(real64),   parameter :: TWOPI_DP    = 6.283185307179586476925286766559_real64
! the weights in the order the optimiser steps them: each block's kernels and gate biases, the readout's map, the
! templates (or the voxels they are the sections of), the scale
integer,        parameter :: NPAR = 2 * HHCNN_NBLK + 3, PAR_WREAD = NPAR - 2, PAR_TMPL = NPAR - 1, PAR_SCALE = NPAR

type, extends(hhcnn_device) :: hhcnn_device_mlx
    private
    type(gpu_session), pointer :: session => null()
    type(gpu_budget),  pointer :: budget  => null()
    type(gpu_traffic), pointer :: traffic => null()
    type(hhcnn_net_shape)      :: shape
    type(mlx_array)            :: p(NPAR)                  ! the weights as the host holds them
    type(mlx_array)            :: mm(NPAR), vv(NPAR)       ! the optimiser's moments, made at the first step
    type(mlx_array)            :: tt                       ! (nread kread, 2 nclasses, 0:mread) the templates' real parts, then their imaginary parts, a matrix an order
    type(mlx_array)            :: tap_ids, tap_wr, tap_wi  ! a network on a volume: the voxels every ray gathers and their weights
    type(mlx_array)            :: sgn                      ! (1,1,1,2,1) the conjugate wrap's signs of the two planes
    type(mlx_array)            :: e1                       ! (1,1,2,1) the real plane alone (a real input channel)
    type(mlx_array)            :: hm                       ! (2, pftsz, 2, 0:mread) the half ring's full-ring harmonics
    type(mlx_array)            :: bm                       ! (rings of the last block, kread) the ring bands' means
    type(mlx_array)            :: r2                       ! (2 (mread+1), 2 pftsz) the rotation grid's basis for Re P, then for Im P
    integer(int64)             :: held   = 0_int64         ! the bytes the network holds resident
    integer(int64)             :: pbytes = 0_int64         ! the bytes of the weights alone: each moment's too
    integer                    :: nvox      = 0, ntaps = 0 ! a network on a volume: its voxels and the taps a ray
    logical                    :: l_volume  = .false.      ! the templates are the sections of the voxels in p(PAR_TMPL)
    logical                    :: l_moments = .false.      ! the moments exist
    logical                    :: l_stale   = .false.      ! a step moved the weights since tt was made
    logical                    :: loaded    = .false.
  contains
    procedure          :: new
    procedure          :: load
    procedure          :: forward
    procedure          :: gradient
    procedure          :: step
    procedure          :: fetch
    procedure          :: kill
    procedure, private :: hold
    procedure, private :: drop
    procedure, private :: forward_tile
    procedure, private :: differentiate
    procedure, private :: download
end type hhcnn_device_mlx

contains

    subroutine new( self, session, budget, traffic, status, message )
        class(hhcnn_device_mlx),        intent(inout) :: self
        type(gpu_session), target,      intent(inout) :: session
        type(gpu_budget),  target,      intent(inout) :: budget
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        call self%kill
        call traffic%called(1)
        status  = 1
        message = 'the network needs a GPU session'
        if( mlx_default_device() /= MLX_DEVICES%gpu ) return
        if( .not. session%is_open() ) return
        self%session => session
        self%budget  => budget
        self%traffic => traffic
        status  = 0
        message = ''
    end subroutine new

    ! nbytes more are resident (negative: released): the budget counts them and the library's cache follows
    subroutine hold( self, nbytes )
        class(hhcnn_device_mlx), intent(inout) :: self
        integer(int64),          intent(in)    :: nbytes
        call self%budget%hold_resident(nbytes)
        call self%session%set_cache_limit(self%budget%cache_bytes(), max(0_int64, nbytes), self%traffic)
        self%held = max(0_int64, self%held + nbytes)
    end subroutine hold

    subroutine load( self, shape, weights, status, message )
        class(hhcnn_device_mlx),       intent(inout) :: self
        type(hhcnn_net_shape),         intent(in)    :: shape
        type(hhcnn_net_weights),       intent(in)    :: weights
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real(real32), allocatable :: hm(:,:,:,:), bm(:,:), r2(:,:), w5(:,:,:,:,:)
        real(real32)   :: sgn(1,1,1,2,1), e1(1,1,2,1), scale(1)
        real(real64)   :: ang
        integer(int64) :: need, room, nsent
        integer        :: ib, st, nrots, k3, kb, m, p, r
        status  = 1
        message = 'the network device was not made'
        if( .not. associated(self%budget) ) return
        call self%drop
        message = 'the network''s shape is not one the device computes'
        if( .not. shape_valid(shape, weights) ) return
        need = hhcnn_weight_bytes(shape)
        if( allocated(weights%voxels) ) need = need + FLOAT_BYTES * (size(weights%voxels,kind=int64) + 3_int64 * size(weights%tap_ids,kind=int64))
        room = self%budget%room_bytes()
        message = 'the network''s weights do not fit the GPU budget'
        if( room >= 0_int64 .and. need > room ) return
        self%shape = shape
        call mlx_reset_peak_memory()
        nrots = 2 * shape%pftsz
        k3    = shape%nkout(HHCNN_NBLK)
        ! F(m) = sum_p [z_p + (-1)^m conj z_p] e^{-i m theta_p}: even orders from the real plane, odd from the imaginary
        allocate(hm(2,shape%pftsz,2,0:shape%mread), source=0._real32)
        do m = 0, shape%mread
            do p = 1, shape%pftsz
                ang = TWOPI_DP * real(m,real64) * real(p-1,real64) / real(nrots,real64)
                if( mod(m,2) == 0 )then
                    hm(1,p,1,m) =  2._real32 * real(cos(ang),real32)
                    hm(2,p,1,m) = -2._real32 * real(sin(ang),real32)
                else
                    hm(1,p,2,m) =  2._real32 * real(sin(ang),real32)
                    hm(2,p,2,m) =  2._real32 * real(cos(ang),real32)
                endif
            enddo
        enddo
        allocate(bm(k3,shape%kread), source=0._real32)
        do kb = 1, shape%kread
            bm(shape%kb0(kb):shape%kb1(kb),kb) = 1._real32 / real(shape%kb1(kb) - shape%kb0(kb) + 1,real32)
        enddo
        ! S(r) = (1/nrots) [Re P(0) + 2 sum_m (Re P(m) cos(m theta_r) - Im P(m) sin(m theta_r))]
        allocate(r2(2*(shape%mread+1),nrots), source=0._real32)
        do r = 1, nrots
            r2(1,r) = real(1._real64 / real(nrots,real64),real32)
            do m = 1, shape%mread
                ang = TWOPI_DP * real(m,real64) * real(r-1,real64) / real(nrots,real64)
                r2(1+m,r)             = real( 2._real64 * cos(ang) / real(nrots,real64),real32)
                r2(shape%mread+2+m,r) = real(-2._real64 * sin(ang) / real(nrots,real64),real32)
            enddo
        enddo
        sgn(1,1,1,:,1) = [1._real32, -1._real32]
        e1(1,1,:,1)    = [1._real32,  0._real32]
        scale(1)       = weights%scale
        st    = 0
        nsent = 0_int64
        do ib = 1, HHCNN_NBLK
            if( st == 0 ) call mlx_from_checked(weights%blk(ib)%w, self%p(2*ib-1), st)
            if( st == 0 ) call mlx_from_checked(weights%blk(ib)%b, self%p(2*ib), st)
            nsent = nsent + size(weights%blk(ib)%w,kind=int64) + size(weights%blk(ib)%b,kind=int64)
        enddo
        if( st == 0 ) call mlx_from_checked(weights%wread, self%p(PAR_WREAD), st)
        if( st == 0 ) call mlx_from_checked(scale, self%p(PAR_SCALE), st)
        self%l_volume = allocated(weights%voxels)
        if( self%l_volume )then
            ! the taps' weights broadcast over the channels: a leading dimension of one
            self%nvox  = size(weights%voxels,2)
            self%ntaps = size(weights%tap_ids,1)
            if( st == 0 ) call mlx_from_checked(weights%voxels, self%p(PAR_TMPL), st)
            if( st == 0 ) call mlx_from_checked(weights%tap_ids, self%tap_ids, st)
            allocate(w5(1,size(weights%tap_wr,1),size(weights%tap_wr,2),size(weights%tap_wr,3),size(weights%tap_wr,4)))
            w5(1,:,:,:,:) = weights%tap_wr
            if( st == 0 ) call mlx_from_checked(w5, self%tap_wr, st)
            w5(1,:,:,:,:) = weights%tap_wi
            if( st == 0 ) call mlx_from_checked(w5, self%tap_wi, st)
            nsent = nsent + size(weights%voxels,kind=int64) + 3_int64 * size(weights%tap_ids,kind=int64)
            deallocate(w5)
        else
            if( st == 0 ) call mlx_from_checked(weights%tmpl, self%p(PAR_TMPL), st)
            nsent = nsent + size(weights%tmpl,kind=int64)
        endif
        if( st == 0 ) call mlx_from_checked(sgn, self%sgn, st)
        if( st == 0 ) call mlx_from_checked(e1, self%e1, st)
        if( st == 0 ) call mlx_from_checked(hm, self%hm, st)
        if( st == 0 ) call mlx_from_checked(bm, self%bm, st)
        if( st == 0 ) call mlx_from_checked(r2, self%r2, st)
        nsent = nsent + size(weights%wread,kind=int64) + size(hm,kind=int64) + size(bm,kind=int64) + size(r2,kind=int64) + 7_int64
        call self%traffic%called(2 * HHCNN_NBLK + 12)
        if( st == 0 )then
            self%tt = templates_of(self, self%p(PAR_TMPL))
            call mlx_eval([self%tt], status=st)
        endif
        if( st /= 0 )then
            message = 'the network''s weights: '//mlx_last_error()
            call self%drop
            return
        endif
        call self%traffic%add_sent(GPU_SENT_WEIGHTS, FLOAT_BYTES * nsent)
        call self%hold(need)
        self%pbytes = hhcnn_weight_bytes(shape)
        if( self%l_volume ) self%pbytes = self%pbytes + FLOAT_BYTES * size(weights%voxels,kind=int64)
        self%loaded = .true.
        ! a tile is work in flight beside what is resident
        self%room = self%budget%work_bytes()
        if( self%budget%room_bytes() >= 0_int64 ) self%room = min(self%room, self%budget%room_bytes())
        if( hhcnn_forward_tile(shape, 1, self%room, self%budget%largest_buffer()) < 1 )then
            message = 'one sample of the network''s forward pass does not fit the GPU budget'
            call self%drop
            return
        endif
        call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
        status  = 0
        message = ''
    end subroutine load

    ! whether the shape is a network of this form and the weights are that shape's
    logical function shape_valid( shape, weights ) result( valid )
        type(hhcnn_net_shape),   intent(in) :: shape
        type(hhcnn_net_weights), intent(in) :: weights
        integer :: ib, taps, kb
        valid = .false.
        if( shape%planes < 2 .or. shape%planes > 3 ) return
        if( min(shape%nk, shape%nclasses, shape%nread, shape%kread) < 1 .or. shape%pftsz < 2 .or. shape%mread < 0 ) return
        if( shape%kread > shape%kread_max .or. shape%cin(1) /= shape%planes - 1 .or. shape%nkin(1) /= shape%nk ) return
        if( .not. (allocated(shape%kb0) .and. allocated(shape%kb1)) ) return
        if( size(shape%kb0) /= shape%kread .or. size(shape%kb1) /= shape%kread ) return
        if( .not. (allocated(weights%wread) .and. allocated(weights%tmpl)) ) return
        taps = merge(3, 1, shape%planes == 2)
        do ib = 1, HHCNN_NBLK
            if( min(shape%cin(ib), shape%cout(ib), shape%nkout(ib)) < 1 .or. 2 * shape%nkout(ib) > shape%nkin(ib) ) return
            if( ib > 1 )then
                if( shape%cin(ib) /= shape%cout(ib-1) .or. shape%nkin(ib) /= shape%nkout(ib-1) ) return
            endif
            if( .not. (allocated(weights%blk(ib)%w) .and. allocated(weights%blk(ib)%b)) ) return
            if( size(weights%blk(ib)%w,1) /= shape%cout(ib) .or. size(weights%blk(ib)%w,2) /= 3 * taps * shape%cin(ib) ) return
            if( size(weights%blk(ib)%b) /= shape%cout(ib) ) return
        enddo
        do kb = 1, shape%kread
            if( shape%kb0(kb) < 1 .or. shape%kb1(kb) < shape%kb0(kb) .or. shape%kb1(kb) > shape%nkout(HHCNN_NBLK) ) return
        enddo
        if( size(weights%wread,1) /= shape%nread - (shape%planes - 2) .or. size(weights%wread,2) /= shape%cout(HHCNN_NBLK) ) return
        if( size(weights%tmpl,kind=int64) /= 2_int64 * shape%nread * shape%kread_max * (shape%mread + 1) * shape%nclasses ) return
        if( allocated(weights%voxels) )then
            ! a volume's voxels with every ray's taps: tap, angle, ring of the last block, class
            if( .not. (allocated(weights%tap_ids) .and. allocated(weights%tap_wr) .and. allocated(weights%tap_wi)) ) return
            if( size(weights%voxels,1) /= shape%nread .or. size(weights%voxels,3) /= 2 .or. size(weights%voxels,2) < 1 ) return
            if( size(weights%tap_wr,kind=int64) /= size(weights%tap_ids,kind=int64) ) return
            if( size(weights%tap_wi,kind=int64) /= size(weights%tap_ids,kind=int64) ) return
            if( size(weights%tap_wr,1) /= size(weights%tap_ids,1) .or. size(weights%tap_wi,1) /= size(weights%tap_ids,1) ) return
            if( size(weights%tap_ids,2) /= shape%pftsz .or. size(weights%tap_ids,3) /= shape%nkout(HHCNN_NBLK) .or. &
                &size(weights%tap_ids,4) /= shape%nclasses ) return
            if( minval(weights%tap_ids) < 1 .or. maxval(weights%tap_ids) > size(weights%voxels,2) ) return
        endif
        valid = .true.
    end function shape_valid

    ! The templates as the readout multiplies them, (nread kread, 2 nclasses, orders): from the host's array (part,
    ! channel, band, order, class) the bands in use, or the sections of the voxels: every ray's gather, the mean
    ! over each ring band, the full-ring harmonics
    function templates_of( self, par ) result( tt )
        class(hhcnn_device_mlx), intent(in) :: self
        type(mlx_array),         intent(in) :: par
        type(mlx_array) :: tt, t5, tk, v1, v2, s1, s2, sv, tf
        integer         :: nread, nq, ncls
        nread = self%shape%nread
        nq    = self%shape%mread + 1
        ncls  = self%shape%nclasses
        if( self%l_volume )then
            v1 = reshape(mlx_slice(par, 3, 1, 1), [nread, self%nvox])
            v2 = reshape(mlx_slice(par, 3, 2, 2), [nread, self%nvox])
            s1 = sum(mlx_take(v1, self%tap_ids, 2) * self%tap_wr, dim=2)
            s2 = sum(mlx_take(v2, self%tap_ids, 2) * self%tap_wi, dim=2)
            sv = mlx_stack([s1, s2], 4)
            tf = mlx_einsum('npkac,kb->npbac', [sv, self%bm])
            tk = mlx_einsum('qpam,npbac->nbcqm', [self%hm, tf])
        else
            t5 = reshape(par, [2, nread, self%shape%kread_max, nq, ncls])
            tk = mlx_permute(mlx_slice(t5, 3, 1, self%shape%kread), [2, 3, 5, 1, 4])
        endif
        tt = reshape(tk, [nread * self%shape%kread, 2 * ncls, nq])
    end function templates_of

    subroutine forward( self, n, x, g, logits, rot, status, message )
        class(hhcnn_device_mlx),       intent(inout) :: self
        integer,                       intent(in)    :: n
        real,             contiguous,  intent(in)    :: x(:,:,:,:), g(:,:)
        real,             contiguous,  intent(out)   :: logits(:,:)
        integer,          contiguous,  intent(out)   :: rot(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real,    allocatable :: xp(:,:,:,:), gp(:,:), lp(:,:)
        integer, allocatable :: rp(:,:)
        integer :: nb, s0, s1
        status  = 1
        message = 'no network is loaded on the device'
        if( .not. self%loaded ) return
        call refresh_templates(self, status)
        if( status /= 0 )then
            message = 'the network''s templates: '//mlx_last_error()
            return
        endif
        status  = 1
        message = 'the batch is not of the network''s shape'
        if( n < 1 .or. size(x,4) < n .or. size(g,2) < n .or. size(logits,2) < n .or. size(rot,2) < n ) return
        if( size(x,1) /= self%shape%pftsz .or. size(x,2) /= self%shape%nk .or. size(x,3) /= self%shape%planes ) return
        if( size(g,1) /= self%shape%nk .or. size(logits,1) /= self%shape%nclasses .or. size(rot,1) /= self%shape%nclasses ) return
        nb = hhcnn_forward_tile(self%shape, n, self%room, self%budget%largest_buffer())
        message = 'one sample of the network''s forward pass does not fit the GPU budget'
        if( nb < 1 ) return
        ! tiles of one size: the library keeps one shape's buffers, so the batch's last tile is filled up with
        ! samples of ones and read in part
        nb = hhcnn_even_tile(n, nb)
        self%tile       = nb
        self%peak_bound = max(self%peak_bound, hhcnn_forward_bytes(self%shape, nb))
        do s0 = 1, n, nb
            s1 = min(n, s0 + nb - 1)
            if( s1 - s0 + 1 == nb )then
                call self%forward_tile(nb, x(:,:,:,s0:s1), g(:,s0:s1), logits(:,s0:s1), rot(:,s0:s1), status, message)
            else
                allocate(xp(size(x,1),size(x,2),size(x,3),nb), gp(size(g,1),nb), source=1.)
                allocate(lp(size(logits,1),nb), rp(size(rot,1),nb))
                xp(:,:,:,1:s1-s0+1) = x(:,:,:,s0:s1)
                gp(:,1:s1-s0+1)     = g(:,s0:s1)
                call self%forward_tile(nb, xp, gp, lp, rp, status, message)
                if( status == 0 )then
                    logits(:,s0:s1) = lp(:,1:s1-s0+1)
                    rot(:,s0:s1)    = rp(:,1:s1-s0+1)
                endif
                deallocate(xp, gp, lp, rp)
            endif
            if( status /= 0 ) return
        enddo
        call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
        status  = 0
        message = ''
    end subroutine forward

    ! the templates made again from the weights a step moved
    subroutine refresh_templates( self, status )
        class(hhcnn_device_mlx), intent(inout) :: self
        integer,                 intent(out)   :: status
        status = 0
        if( .not. self%l_stale ) return
        self%tt = templates_of(self, self%p(PAR_TMPL))
        call mlx_eval([self%tt], status=status)
        call self%traffic%called(8)
        self%l_stale = status /= 0
    end subroutine refresh_templates

    ! one tile's forward pass: the upload, the graph, its evaluation, the logits and rotations fetched
    subroutine forward_tile( self, nb, x, g, logits, rot, status, message )
        class(hhcnn_device_mlx),       intent(inout) :: self
        integer,                       intent(in)    :: nb
        real,             contiguous,  intent(in)    :: x(:,:,:,:), g(:,:)
        real,             contiguous,  intent(out)   :: logits(:,:)
        integer,          contiguous,  intent(out)   :: rot(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(mlx_array) :: xd, gd, z5, dc, lg, rt
        real(real64)    :: t0
        integer         :: st, ncalls
        ncalls = 0
        call upload_batch(self, nb, x, g, xd, gd, ncalls, status, message)
        if( status /= 0 ) return
        status = 1
        call blocks(self, nb, xd, gd, self%p, z5, dc, ncalls)
        call readout(self, nb, z5, dc, lg, rt, ncalls)
        t0 = omp_get_wtime()
        call mlx_eval([lg, rt], status=st)
        if( st /= 0 )then
            message = 'the network''s forward pass: '//mlx_last_error()
            return
        endif
        call self%traffic%add_wait(omp_get_wtime() - t0)
        t0 = omp_get_wtime()
        call mlx_to(logits, lg, status=st)
        if( st == 0 ) call mlx_to(rot, rt, status=st)
        if( st /= 0 )then
            message = 'the network''s logits: '//mlx_last_error()
            return
        endif
        call self%traffic%add_copies(omp_get_wtime() - t0)
        call self%traffic%add_fetched(GPU_FETCHED_LOGITS, FLOAT_BYTES * (size(logits,kind=int64) + size(rot,kind=int64)))
        call self%traffic%called(ncalls + 3)
        status  = 0
        message = ''
    end subroutine forward_tile

    ! a batch's tensors on the card, with the first block's ring weights where the network normalises under them
    subroutine upload_batch( self, nb, x, g, xd, gd, ncalls, status, message )
        class(hhcnn_device_mlx),       intent(inout) :: self
        integer,                       intent(in)    :: nb
        real,             contiguous,  intent(in)    :: x(:,:,:,:), g(:,:)
        type(mlx_array),               intent(inout) :: xd, gd
        integer,                       intent(inout) :: ncalls
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real(real32), allocatable :: g3(:,:)
        integer :: st
        status = 1
        call mlx_from_checked(x, xd, st)
        if( st /= 0 )then
            message = 'the batch''s upload: '//mlx_last_error()
            return
        endif
        call self%traffic%add_sent(GPU_SENT_FEATURES, FLOAT_BYTES * size(x,kind=int64))
        ncalls = ncalls + 1
        if( self%shape%planes == 2 )then
            call ring_weights(self%shape%nk, self%shape%norm_eps, nb, g, g3)
            call mlx_from_checked(g3, gd, st)
            if( st /= 0 )then
                message = 'the batch''s ring weights: '//mlx_last_error()
                return
            endif
            call self%traffic%add_sent(GPU_SENT_FEATURES, FLOAT_BYTES * size(g3,kind=int64))
            ncalls = ncalls + 1
        endif
        status  = 0
        message = ''
    end subroutine upload_batch

    ! The first block's normaliser needs each ring's weight with its two neighbours' (zero outside the band), each
    ! with the share eps of that offset's band mean: g3(offset, ring and sample)
    subroutine ring_weights( nk, eps, nb, g, g3 )
        integer,                   intent(in)  :: nk, nb
        real,                      intent(in)  :: eps, g(:,:)
        real(real32), allocatable, intent(out) :: g3(:,:)
        real(real32) :: gbar, v
        integer      :: s, ik, k, kk
        allocate(g3(3,nk*nb))
        do s = 1, nb
            do ik = -1, 1
                gbar = 0._real32
                do k = 1, nk
                    kk = k + ik
                    if( kk >= 1 .and. kk <= nk ) gbar = gbar + g(kk,s)
                enddo
                gbar = eps * gbar / real(nk,real32)
                do k = 1, nk
                    kk = k + ik
                    v  = gbar
                    if( kk >= 1 .and. kk <= nk ) v = v + g(kk,s)
                    g3(ik+2,k+nk*(s-1)) = v
                enddo
            enddo
        enddo
    end subroutine ring_weights

    ! The three planes of xd (pftsz, nk, 3, nb) as the first block's input a5 (2, pftsz, nk, 2, nb), the ray and
    ! the real transfer plane, and the readout's first channel dc (1, pftsz, kread, 2, nb): the ray under the
    ! transfer plane, averaged over the rings each ring of the last block covers and over the ring bands
    subroutine split_planes( self, nb, xd, a5, dc, ncalls )
        class(hhcnn_device_mlx), intent(in)    :: self
        integer,                 intent(in)    :: nb
        type(mlx_array),         intent(in)    :: xd
        type(mlx_array),         intent(out)   :: a5, dc
        integer,                 intent(inout) :: ncalls
        type(mlx_array) :: ray, ctf, r5, c5, prod, dm, db
        integer         :: pftsz, nk, k3, npool
        pftsz = self%shape%pftsz
        nk    = self%shape%nk
        k3    = self%shape%nkout(HHCNN_NBLK)
        npool = 2**HHCNN_NBLK
        ray   = mlx_slice(xd, 3, 1, 2)
        ctf   = mlx_slice(xd, 3, 3, 3)
        r5    = reshape(ray, [1, pftsz, nk, 2, nb])
        c5    = reshape(ctf * self%e1, [1, pftsz, nk, 2, nb])
        a5    = mlx_concatenate([r5, c5], 1)
        prod  = mlx_slice(ray * ctf, 2, 1, npool * k3)
        dm    = sum(reshape(prod, [pftsz, npool, k3, 2, nb]), dim=2) * (1._real32 / real(npool,real32))
        db    = mlx_einsum('pkas,kb->pbas', [dm, self%bm])
        dc    = reshape(db, [1, pftsz, self%shape%kread, 2, nb])
        ncalls = ncalls + 14
    end subroutine split_planes

    ! the three blocks of a batch xd under the weights par (each block's kernels, then its gate biases): the last
    ! block's maps z5 and, for a network with a transfer plane, the readout's first channel dc
    subroutine blocks( self, nb, xd, gd, par, z5, dc, ncalls )
        class(hhcnn_device_mlx), intent(in)    :: self
        integer,                 intent(in)    :: nb
        type(mlx_array),         intent(in)    :: xd, gd, par(:)
        type(mlx_array),         intent(inout) :: z5, dc
        integer,                 intent(inout) :: ncalls
        type(mlx_array) :: a5
        integer         :: ib
        if( self%shape%planes == 2 )then
            a5     = reshape(xd, [1, self%shape%pftsz, self%shape%nk, 2, nb])
            ncalls = ncalls + 1
        else
            call split_planes(self, nb, xd, a5, dc, ncalls)
        endif
        do ib = 1, HHCNN_NBLK
            z5 = block(self, ib, nb, a5, gd, par(2*ib-1), par(2*ib), ncalls)
            a5 = z5
        enddo
    end subroutine blocks

    ! One block: the convolution of a5 (cin, pftsz, nkin, 2, nb) with the kernels w as the host holds them, the first block's
    ! normalisation under the ring weights gd, the modulus gate with the biases b, the mean over ring pairs
    ! (cout, pftsz, nkout, 2, nb)
    function block( self, ib, nb, a5, gd, w, b, ncalls ) result( zp )
        class(hhcnn_device_mlx), intent(in)    :: self
        integer,                 intent(in)    :: ib, nb
        type(mlx_array),         intent(in)    :: a5, gd, w, b
        integer,                 intent(inout) :: ncalls
        type(mlx_array)     :: zp, lo, hi, ap, a4, wt, y, pre5, w2, wsq, d, wn, m, f, z, zs
        type(mlx_conv_spec) :: spec
        integer             :: pftsz, cin, cout, nkin, nkout, taps
        pftsz = self%shape%pftsz
        cin   = self%shape%cin(ib)
        cout  = self%shape%cout(ib)
        nkin  = self%shape%nkin(ib)
        nkout = self%shape%nkout(ib)
        taps  = merge(3, 1, self%shape%planes == 2)
        if( taps == 3 )then
            ! what passes an end of the half ring returns from the other end with its imaginary part negated
            lo = mlx_slice(a5, 2, pftsz, pftsz) * self%sgn
            hi = mlx_slice(a5, 2, 1, 1) * self%sgn
            ap = mlx_concatenate([lo, a5, hi], 2)
            a4 = reshape(ap, [cin, pftsz + 2, nkin, 2 * nb])
            ncalls = ncalls + 6
        else
            a4 = reshape(a5, [cin, pftsz, nkin, 2 * nb])
            ncalls = ncalls + 1
        endif
        ! the kernels' columns are the input channel, then the angle, then the ring
        wt = reshape(transpose(w), [cin, taps, 3, cout])
        spec%padding = [0, 1]
        y    = mlx_conv2d(a4, wt, spec)
        pre5 = reshape(y, [cout, pftsz, nkin, 2, nb])
        ncalls = ncalls + 4
        if( ib == 1 .and. self%shape%planes == 2 )then
            ! the response times the filter's norm over its energy under the ring weights, one factor a channel and ring
            w2   = w * w
            wsq  = sum(reshape(w2, [cout, 3, 3]), dim=2)
            d    = matmul(wsq, gd)
            d    = merge(d, mlx_ones_like(d), d > 0._real32)
            wn   = sqrt(sum(w2, dim=2, keepdims=.true.))
            pre5 = pre5 * reshape(wn / d, [cout, 1, nkin, 1, nb])
            ncalls = ncalls + 12
        endif
        m  = sqrt(sum(pre5 * pre5, dim=4, keepdims=.true.) + self%shape%gate_delta2)
        f  = max(m + reshape(b, [cout, 1, 1, 1, 1]), 0._real32) / m
        z  = pre5 * f
        zs = mlx_slice(z, 3, 1, 2 * nkout)
        zp = sum(reshape(zs, [cout, pftsz, 2, nkout, 2, nb]), dim=3) * 0.5_real32
        ncalls = ncalls + 13
    end function block

    ! Every class's score at every rotation of the map and of its reflection, (nb, nclasses, sides, rotations),
    ! from the last block's maps z5 under the readout's map wread and the templates tt: the readout map and its
    ! spectrum, the samples' spectra against every class's template as one matrix product an order, the scores as
    ! one product with the grid's basis
    function scores( self, nb, z5, dc, wread, tt, ncalls ) result( sc )
        class(hhcnn_device_mlx), intent(in)    :: self
        integer,                 intent(in)    :: nb
        type(mlx_array),         intent(in)    :: z5, dc, wread, tt
        integer,                 intent(inout) :: ncalls
        type(mlx_array) :: sc, fw, fb, fm, fh, f3, p5, pr, pim, u, v, w, y, pa, pb, q, qr
        integer         :: ncls, nq, nrots, nside
        ncls  = self%shape%nclasses
        nq    = self%shape%mread + 1
        nrots = 2 * self%shape%pftsz
        nside = merge(2, 1, self%shape%l_refl)
        fw = mlx_einsum('nc,cpkas->npkas', [wread, z5])
        fb = mlx_einsum('npkas,kb->npbas', [fw, self%bm])
        if( self%shape%planes == 2 )then
            fm = fb
        else
            fm = mlx_concatenate([dc, fb], 1)
            ncalls = ncalls + 1
        endif
        ! the spectra, a row a sample and part (the samples' real parts, then their imaginary parts), a matrix an order
        fh = mlx_einsum('qpam,npbas->sqnbm', [self%hm, fm])
        f3 = reshape(fh, [2 * nb, self%shape%nread * self%shape%kread, nq])
        ! against the templates' real parts, then their imaginary parts: fr.tr, fr.ti, fi.tr, fi.ti
        p5  = reshape(matmul(f3, tt), [nb, 2, ncls, 2, nq])
        pr  = mlx_slice(p5, 2, 1, 1)
        pim = mlx_slice(p5, 2, 2, 2)
        u   = mlx_slice(pr, 4, 1, 1)
        y   = mlx_slice(pr, 4, 2, 2)
        w   = mlx_slice(pim, 4, 1, 1)
        v   = mlx_slice(pim, 4, 2, 2)
        ! Re P = fr.tr + fi.ti, Im P = fi.tr - fr.ti; the reflection's are the conjugate spectrum's. S(r) is the
        ! basis against the two, the map's rows then the reflection's
        pa = u + v
        pb = w - y
        q  = mlx_concatenate([pa, pb], 5)
        ncalls = ncalls + 15
        if( self%shape%l_refl )then
            pa = u - v
            pb = -(w + y)
            qr = mlx_concatenate([pa, pb], 5)
            q  = mlx_concatenate([q, qr], 4)
            ncalls = ncalls + 5
        endif
        sc = reshape(matmul(reshape(q, [nb * ncls * nside, 2 * nq]), self%r2), [nb, ncls, nside, nrots])
        ncalls = ncalls + 3
    end function scores

    ! The readout of the last block's maps z5 under the device's weights: lg (nclasses, nb) the logits, rt the
    ! rotation that scored each class, the first of equals, negative where the reflection beat the map
    subroutine readout( self, nb, z5, dc, lg, rt, ncalls )
        class(hhcnn_device_mlx), intent(in)    :: self
        integer,                 intent(in)    :: nb
        type(mlx_array),         intent(in)    :: z5, dc
        type(mlx_array),         intent(out)   :: lg, rt
        integer,                 intent(inout) :: ncalls
        type(mlx_array) :: sc, sm, smr, lc, lr, ls
        integer         :: ncls, nside
        ncls  = self%shape%nclasses
        nside = merge(2, 1, self%shape%l_refl)
        sc = scores(self, nb, z5, dc, self%p(PAR_WREAD), self%tt, ncalls)
        ! one pass for each score's best rotation, the first of equals; its value is read at that place
        lc = maxloc(sc, 4, keepdims=.true.)
        sm = reshape(mlx_take_along_dim(sc, lc, 4), [nb, ncls, nside])
        lc = reshape(lc, [nb, ncls, nside])
        ncalls = ncalls + 4
        if( self%shape%l_refl )then
            smr = reshape(mlx_slice(sm, 3, 2, 2), [nb, ncls])
            lr  = reshape(mlx_slice(lc, 3, 2, 2), [nb, ncls])
            sm  = reshape(mlx_slice(sm, 3, 1, 1), [nb, ncls])
            rt  = reshape(mlx_slice(lc, 3, 1, 1), [nb, ncls])
            rt  = merge(-lr, rt, smr > sm)
            sm  = max(sm, smr)
            ncalls = ncalls + 11
        else
            sm = reshape(sm, [nb, ncls])
            rt = reshape(lc, [nb, ncls])
            ncalls = ncalls + 2
        endif
        if( self%shape%l_lse )then
            ls = mlx_logsumexp(sc * self%p(PAR_SCALE), [3, 4])
            ncalls = ncalls + 2
        else
            ls = sm * self%p(PAR_SCALE)
            ncalls = ncalls + 1
        endif
        ! a column a sample, as the host reads them
        lg = transpose(ls)
        rt = transpose(rt)
        ncalls = ncalls + 2
    end subroutine readout

    ! One tile's loss differentiated with respect to every weight and, in the templates' place, to the templates'
    ! matrix: values (the tile's loss, the logits a column a sample, each sample's loss) and grads (one array each,
    ! summed over the tile), as nodes not yet evaluated. The loss is a procedure of this routine, which the library
    ! calls while the routine runs; the function made of it is released before the return
    subroutine differentiate( self, n, x, g, t, values, grads, status, message, tq, tqc )
        class(hhcnn_device_mlx),                intent(inout) :: self
        integer,                                intent(in)    :: n
        real,             contiguous,           intent(in)    :: x(:,:,:,:), g(:,:), t(:,:)
        type(mlx_array),  allocatable,          intent(out)   :: values(:), grads(:)
        integer,                                intent(out)   :: status
        character(len=:), allocatable,          intent(out)   :: message
        real,             contiguous, optional, intent(in)    :: tq(:,:,:)
        integer,          contiguous, optional, intent(in)    :: tqc(:,:)
        type(mlx_function)      :: f
        type(mlx_grad_function) :: gf
        type(mlx_array)         :: xd, gd, td, cls, clsr, tqd, par(NPAR)
        real(real32), allocatable :: trow(:,:), tq4(:,:,:,:)
        integer,      allocatable :: c2(:,:), c4(:,:,:,:)
        integer :: st, ncalls, kq, nside, nrots, ncls, i, k, side, argnums(NPAR)
        logical :: l_rot
        ncls   = self%shape%nclasses
        nrots  = 2 * self%shape%pftsz
        nside  = merge(2, 1, self%shape%l_refl)
        kq     = 0
        l_rot  = present(tq)
        if( l_rot ) kq = size(tq,2)
        ncalls = 0
        call upload_batch(self, n, x, g, xd, gd, ncalls, status, message)
        if( status /= 0 ) return
        status = 1
        ! the targets a row a sample
        allocate(trow(n,ncls))
        do i = 1, n
            trow(i,:) = t(:,i)
        enddo
        call mlx_from_checked(trow, td, st)
        call self%traffic%add_sent(GPU_SENT_FEATURES, FLOAT_BYTES * size(trow,kind=int64))
        if( l_rot .and. st == 0 )then
            ! each row's target classes (a class of none reads the first, against targets of zero) and its
            ! rotation targets, the map's rotations then the reflection's
            allocate(c2(n,kq), c4(n,kq,nside,nrots), tq4(n,kq,nside,nrots))
            do i = 1, n
                do k = 1, kq
                    c2(i,k)     = max(1, min(ncls, tqc(k,i)))
                    c4(i,k,:,:) = c2(i,k)
                    do side = 1, nside
                        tq4(i,k,side,:) = 0._real32
                        if( tqc(k,i) >= 1 ) tq4(i,k,side,:) = tq((side-1)*nrots+1:side*nrots,k,i)
                    enddo
                enddo
            enddo
            call mlx_from_checked(c2, cls, st)
            if( st == 0 ) call mlx_from_checked(c4, clsr, st)
            if( st == 0 ) call mlx_from_checked(tq4, tqd, st)
            call self%traffic%add_sent(GPU_SENT_FEATURES, FLOAT_BYTES * (size(c2,kind=int64) + 2_int64 * size(tq4,kind=int64)))
            ncalls = ncalls + 3
        endif
        if( st /= 0 )then
            message = 'the batch''s targets: '//mlx_last_error()
            return
        endif
        do k = 1, NPAR
            par(k) = self%p(k)
        enddo
        par(PAR_TMPL) = self%tt
        argnums = [(i, i = 1, NPAR)]
        f  = mlx_function(tile_loss)
        gf = mlx_value_and_grad(f, argnums)
        call gf%apply(par, values, grads, st)
        call gf%kill
        call f%kill
        call self%traffic%called(ncalls + 4)
        if( st /= 0 )then
            message = 'the network''s gradient: '//mlx_last_error()
            return
        endif
        status  = 0
        message = ''

    contains

        ! The loss of the tile under the weights given: each sample's cross-entropy against its soft targets and,
        ! with rotation targets, each target class's logit against its scaled scores under them; the outputs are
        ! the tile's sum, the logits a column a sample and the samples' losses
        subroutine tile_loss( inputs, outputs, status_here )
            type(mlx_array),              intent(in)  :: inputs(:)
            type(mlx_array), allocatable, intent(out) :: outputs(:)
            integer,                      intent(out) :: status_here
            type(mlx_array) :: z5, dc, sc, ss, lg, lz, ls, lgk, sck, rot
            integer         :: nc
            status_here = 1
            if( size(inputs) /= NPAR ) return
            nc = 0
            call blocks(self, n, xd, gd, inputs, z5, dc, nc)
            sc = scores(self, n, z5, dc, inputs(PAR_WREAD), inputs(PAR_TMPL), nc)
            if( self%shape%l_lse )then
                ss = sc * inputs(PAR_SCALE)
                lg = mlx_logsumexp(ss, [3, 4])
            else
                lg = maxval(maxval(sc, 4), 3) * inputs(PAR_SCALE)
            endif
            lz = mlx_logsumexp(lg, 2, .true.)
            ls = sum(td * (lz - lg), dim=2)
            if( l_rot )then
                lgk = reshape(mlx_take_along_dim(lg, cls, 2), [n, kq, 1, 1])
                sck = mlx_take_along_dim(ss, clsr, 2)
                rot = sum(reshape(tqd * (lgk - sck), [n, kq * nside * nrots]), dim=2)
                ls  = ls + rot
            endif
            allocate(outputs(3))
            outputs(1)  = sum(ls)
            outputs(2)  = transpose(lg)
            outputs(3)  = ls
            status_here = 0
        end subroutine tile_loss

    end subroutine differentiate

    ! The gradient of a batch's loss with respect to every weight, evaluated: grads one array a weight, summed over
    ! the batch, with each sample's loss and the logits. The batch is differentiated in tiles the budget admits, all
    ! of one size (the last filled up with samples of zero targets, which add nothing), their gradients added; the
    ! gradient of the templates' matrix is then taken to the templates, or to the voxels they are the sections of,
    ! by one product with the transposed Jacobian of that map
    subroutine batch_gradient( self, n, x, g, t, grads, losses, logits, status, message, tq, tqc )
        class(hhcnn_device_mlx),                intent(inout) :: self
        integer,                                intent(in)    :: n
        real,             contiguous,           intent(in)    :: x(:,:,:,:), g(:,:), t(:,:)
        type(mlx_array),                        intent(inout) :: grads(NPAR)
        real,             contiguous,           intent(out)   :: losses(:), logits(:,:)
        integer,                                intent(out)   :: status
        character(len=:), allocatable,          intent(out)   :: message
        real,             contiguous, optional, intent(in)    :: tq(:,:,:)
        integer,          contiguous, optional, intent(in)    :: tqc(:,:)
        type(mlx_array), allocatable :: values(:), gr(:), outs(:), vjps(:)
        type(mlx_function) :: ft
        real,    allocatable :: xp(:,:,:,:), gp(:,:), tp(:,:), tqp(:,:,:), lp(:), lgp(:,:)
        integer, allocatable :: tcp(:,:)
        real(real64) :: t0
        integer      :: st, nb, s0, s1, m, k, kq, nside, nrots
        logical      :: l_rot
        status  = 1
        message = 'no network is loaded on the device'
        if( .not. self%loaded ) return
        nrots = 2 * self%shape%pftsz
        nside = merge(2, 1, self%shape%l_refl)
        l_rot = present(tq)
        kq    = 0
        message = 'the batch is not of the network''s shape'
        if( n < 1 .or. size(x,4) < n .or. size(g,2) < n .or. size(t,2) < n .or. size(losses) < n .or. size(logits,2) < n ) return
        if( size(x,1) /= self%shape%pftsz .or. size(x,2) /= self%shape%nk .or. size(x,3) /= self%shape%planes ) return
        if( size(g,1) /= self%shape%nk .or. size(t,1) /= self%shape%nclasses .or. size(logits,1) /= self%shape%nclasses ) return
        if( l_rot )then
            message = 'the rotation targets are not of the network''s shape'
            if( .not. present(tqc) .or. .not. self%shape%l_lse ) return
            kq = size(tq,2)
            if( size(tq,1) /= nside * nrots .or. size(tq,3) < n .or. size(tqc,1) /= kq .or. size(tqc,2) < n .or. kq < 1 ) return
        endif
        nb = hhcnn_even_tile(n, hhcnn_train_tile(self%shape, n, self%nvox, self%ntaps, self%room))
        message = 'a training step on one sample does not fit the GPU budget'
        if( nb < 1 ) return
        self%tile       = nb
        self%peak_bound = max(self%peak_bound, hhcnn_train_bytes(self%shape, nb, self%nvox, self%ntaps))
        call refresh_templates(self, st)
        if( st /= 0 )then
            message = 'the network''s templates: '//mlx_last_error()
            return
        endif
        if( mod(n, nb) /= 0 )then
            allocate(xp(size(x,1),size(x,2),size(x,3),nb), gp(size(g,1),nb), source=1.)
            allocate(tp(size(t,1),nb), lp(nb), lgp(size(logits,1),nb), source=0.)
            if( l_rot )then
                allocate(tqp(size(tq,1),kq,nb), source=0.)
                allocate(tcp(kq,nb), source=0)
            endif
        endif
        do s0 = 1, n, nb
            s1 = min(n, s0 + nb - 1)
            m  = s1 - s0 + 1
            if( m == nb )then
                ! an absent array is not handed on: the call is made with or without the rotation targets
                if( l_rot )then
                    call self%differentiate(nb, x(:,:,:,s0:s1), g(:,s0:s1), t(:,s0:s1), values, gr, status, message, tq(:,:,s0:s1), &
                        &tqc(:,s0:s1))
                else
                    call self%differentiate(nb, x(:,:,:,s0:s1), g(:,s0:s1), t(:,s0:s1), values, gr, status, message)
                endif
            else
                xp(:,:,:,1:m) = x(:,:,:,s0:s1)
                gp(:,1:m)     = g(:,s0:s1)
                tp(:,1:m)     = t(:,s0:s1)
                if( l_rot )then
                    tqp(:,:,1:m) = tq(:,:,s0:s1)
                    tcp(:,1:m)   = tqc(:,s0:s1)
                    call self%differentiate(nb, xp, gp, tp, values, gr, status, message, tqp, tcp)
                else
                    call self%differentiate(nb, xp, gp, tp, values, gr, status, message)
                endif
            endif
            if( status /= 0 ) return
            status = 1
            do k = 1, NPAR
                if( s0 == 1 )then
                    grads(k) = gr(k)
                else
                    grads(k) = grads(k) + gr(k)
                endif
            enddo
            t0 = omp_get_wtime()
            call mlx_eval(grads, status=st)
            if( st == 0 ) call mlx_eval(values, status=st)
            call self%traffic%add_wait(omp_get_wtime() - t0)
            if( st == 0 )then
                t0 = omp_get_wtime()
                if( m == nb )then
                    call mlx_to(losses(s0:s1), values(3), status=st)
                    if( st == 0 ) call mlx_to(logits(:,s0:s1), values(2), status=st)
                else
                    call mlx_to(lp, values(3), status=st)
                    if( st == 0 ) call mlx_to(lgp, values(2), status=st)
                    losses(s0:s1)   = lp(1:m)
                    logits(:,s0:s1) = lgp(:,1:m)
                endif
                call self%traffic%add_copies(omp_get_wtime() - t0)
                call self%traffic%add_fetched(GPU_FETCHED_LOGITS, FLOAT_BYTES * int(m,int64) * (size(logits,1) + 1))
            endif
            call self%traffic%called(NPAR + 4)
            if( st /= 0 )then
                message = 'the network''s gradient: '//mlx_last_error()
                return
            endif
        enddo
        ! from the templates' matrix to what it is made of
        ft = mlx_function(templates_map)
        call mlx_vjp(ft, [self%p(PAR_TMPL)], [grads(PAR_TMPL)], outs, vjps)
        call ft%kill
        grads(PAR_TMPL) = vjps(1)
        t0 = omp_get_wtime()
        call mlx_eval([grads(PAR_TMPL)], status=st)
        call self%traffic%add_wait(omp_get_wtime() - t0)
        call self%traffic%called(4)
        call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
        if( st /= 0 )then
            message = 'the templates'' gradient: '//mlx_last_error()
            return
        endif
        status  = 0
        message = ''

    contains

        ! the templates' matrix of the templates or voxels given
        subroutine templates_map( inputs, outputs, status_here )
            type(mlx_array),              intent(in)  :: inputs(:)
            type(mlx_array), allocatable, intent(out) :: outputs(:)
            integer,                      intent(out) :: status_here
            status_here = 1
            if( size(inputs) /= 1 ) return
            allocate(outputs(1))
            outputs(1)  = templates_of(self, inputs(1))
            status_here = 0
        end subroutine templates_map

    end subroutine batch_gradient

    subroutine gradient( self, n, x, g, t, grads, losses, logits, status, message, tq, tqc )
        class(hhcnn_device_mlx),                intent(inout) :: self
        integer,                                intent(in)    :: n
        real,             contiguous,           intent(in)    :: x(:,:,:,:), g(:,:), t(:,:)
        type(hhcnn_net_weights),                intent(inout) :: grads
        real,             contiguous,           intent(out)   :: losses(:), logits(:,:)
        integer,                                intent(out)   :: status
        character(len=:), allocatable,          intent(out)   :: message
        real,             contiguous, optional, intent(in)    :: tq(:,:,:)
        integer,          contiguous, optional, intent(in)    :: tqc(:,:)
        type(mlx_array) :: gr(NPAR)
        integer         :: st
        call batch_gradient(self, n, x, g, t, gr, losses, logits, status, message, tq, tqc)
        if( status /= 0 ) return
        call self%download(gr, grads, st)
        if( st /= 0 )then
            status  = 1
            message = 'the network''s gradient: '//mlx_last_error()
        endif
    end subroutine gradient

    subroutine step( self, n, x, g, t, lr, wd, bc1, bc2, losses, logits, status, message, tq, tqc )
        class(hhcnn_device_mlx),                intent(inout) :: self
        integer,                                intent(in)    :: n
        real,             contiguous,           intent(in)    :: x(:,:,:,:), g(:,:), t(:,:)
        real,                                   intent(in)    :: lr, wd, bc1, bc2
        real,             contiguous,           intent(out)   :: losses(:), logits(:,:)
        integer,                                intent(out)   :: status
        character(len=:), allocatable,          intent(out)   :: message
        real,             contiguous, optional, intent(in)    :: tq(:,:,:)
        integer,          contiguous, optional, intent(in)    :: tqc(:,:)
        type(mlx_array) :: gr(NPAR), gs, g4, s2, mid, upd, ev(3*NPAR)
        real(real64)    :: t0
        real(real32)    :: scl, b1, b2
        integer         :: st, k, ib
        logical         :: l_kernel
        call batch_gradient(self, n, x, g, t, gr, losses, logits, status, message, tq, tqc)
        if( status /= 0 ) return
        status = 1
        if( .not. self%l_moments )then
            do k = 1, NPAR
                self%mm(k) = mlx_zeros_like(self%p(k))
                self%vv(k) = mlx_zeros_like(self%p(k))
            enddo
            call self%hold(2_int64 * self%pbytes)
            self%l_moments = .true.
        endif
        scl = 1._real32 / real(n,real32)
        b1  = self%shape%adam_beta1
        b2  = self%shape%adam_beta2
        do k = 1, NPAR
            gs = gr(k) * scl
            ib = (k + 1) / 2
            l_kernel = k <= 2 * HHCNN_NBLK .and. mod(k,2) == 1
            if( l_kernel .and. self%shape%planes == 2 )then
                ! a symmetric kernel's two angle offsets share one weight: their gradients summed onto both
                g4  = reshape(gs, [self%shape%cout(ib), self%shape%cin(ib), 3, 3])
                s2  = mlx_slice(g4, 3, 1, 1) + mlx_slice(g4, 3, 3, 3)
                mid = mlx_slice(g4, 3, 2, 2)
                g4  = mlx_concatenate([s2, mid, s2], 3)
                gs  = reshape(g4, [self%shape%cout(ib), 9 * self%shape%cin(ib)])
            endif
            self%mm(k) = self%mm(k) * b1 + gs * (1._real32 - b1)
            self%vv(k) = self%vv(k) * b2 + gs * gs * (1._real32 - b2)
            upd = (self%mm(k) * (1._real32 / bc1)) / (sqrt(self%vv(k) * (1._real32 / bc2)) + self%shape%adam_eps)
            ! the decay acts on the kernels and on the readout's map alone
            if( l_kernel .or. k == PAR_WREAD ) upd = upd + self%p(k) * wd
            self%p(k) = self%p(k) - upd * lr
        enddo
        do k = 1, NPAR
            ev(k)        = self%p(k)
            ev(NPAR+k)   = self%mm(k)
            ev(2*NPAR+k) = self%vv(k)
        enddo
        t0 = omp_get_wtime()
        call mlx_eval(ev, status=st)
        call self%traffic%add_wait(omp_get_wtime() - t0)
        call self%traffic%called(14 * NPAR + 1)
        self%l_stale = .true.
        call self%traffic%note_memory(mlx_peak_memory(), mlx_active_memory(), cache=mlx_cache_memory())
        if( st /= 0 )then
            message = 'the network''s step: '//mlx_last_error()
            return
        endif
        status  = 0
        message = ''
    end subroutine step

    subroutine fetch( self, weights, status, message )
        class(hhcnn_device_mlx),       intent(inout) :: self
        type(hhcnn_net_weights),       intent(inout) :: weights
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        integer :: st
        status  = 1
        message = 'no network is loaded on the device'
        if( .not. self%loaded ) return
        call self%download(self%p, weights, st)
        if( st /= 0 )then
            message = 'the network''s weights: '//mlx_last_error()
            return
        endif
        status  = 0
        message = ''
    end subroutine fetch

    ! One array a weight (the weights themselves, or their gradients) into the host's record, each array allocated
    ! to its shape: the templates, or for a network on a volume the voxels
    subroutine download( self, arr, weights, status )
        class(hhcnn_device_mlx), intent(inout) :: self
        type(mlx_array),         intent(in)    :: arr(:)
        type(hhcnn_net_weights), intent(inout) :: weights
        integer,                 intent(out)   :: status
        real(real32)   :: scale(1)
        real(real64)   :: t0
        integer(int64) :: nfetched
        integer        :: ib, taps
        taps     = merge(3, 1, self%shape%planes == 2)
        nfetched = 1_int64
        status   = 0
        t0 = omp_get_wtime()
        do ib = 1, HHCNN_NBLK
            if( allocated(weights%blk(ib)%w) ) deallocate(weights%blk(ib)%w)
            if( allocated(weights%blk(ib)%b) ) deallocate(weights%blk(ib)%b)
            allocate(weights%blk(ib)%w(self%shape%cout(ib),3*taps*self%shape%cin(ib)), weights%blk(ib)%b(self%shape%cout(ib)))
            if( status == 0 ) call mlx_to(weights%blk(ib)%w, arr(2*ib-1), status=status)
            if( status == 0 ) call mlx_to(weights%blk(ib)%b, arr(2*ib), status=status)
            nfetched = nfetched + size(weights%blk(ib)%w,kind=int64) + size(weights%blk(ib)%b,kind=int64)
        enddo
        if( allocated(weights%wread) ) deallocate(weights%wread)
        allocate(weights%wread(self%shape%nread-(self%shape%planes-2),self%shape%cout(HHCNN_NBLK)))
        if( status == 0 ) call mlx_to(weights%wread, arr(PAR_WREAD), status=status)
        if( status == 0 ) call mlx_to(scale, arr(PAR_SCALE), status=status)
        weights%scale = scale(1)
        nfetched = nfetched + size(weights%wread,kind=int64)
        if( self%l_volume )then
            if( allocated(weights%voxels) ) deallocate(weights%voxels)
            allocate(weights%voxels(self%shape%nread,self%nvox,2))
            if( status == 0 ) call mlx_to(weights%voxels, arr(PAR_TMPL), status=status)
            nfetched = nfetched + size(weights%voxels,kind=int64)
        else
            if( allocated(weights%tmpl) ) deallocate(weights%tmpl)
            allocate(weights%tmpl(2*self%shape%nread*self%shape%kread_max*(self%shape%mread+1)*self%shape%nclasses))
            if( status == 0 ) call mlx_to(weights%tmpl, arr(PAR_TMPL), status=status)
            nfetched = nfetched + size(weights%tmpl,kind=int64)
        endif
        call self%traffic%add_copies(omp_get_wtime() - t0)
        call self%traffic%add_fetched(GPU_FETCHED_WEIGHTS, FLOAT_BYTES * nfetched)
        call self%traffic%called(2 * HHCNN_NBLK + 3)
    end subroutine download

    ! the network leaves the device: its arrays released and its hold given back
    subroutine drop( self )
        class(hhcnn_device_mlx), intent(inout) :: self
        integer :: k
        do k = 1, NPAR
            call self%p(k)%kill()
            call self%mm(k)%kill()
            call self%vv(k)%kill()
        enddo
        call self%tt%kill()
        call self%tap_ids%kill()
        call self%tap_wr%kill()
        call self%tap_wi%kill()
        call self%sgn%kill()
        call self%e1%kill()
        call self%hm%kill()
        call self%bm%kill()
        call self%r2%kill()
        if( self%held > 0_int64 ) call self%hold(-self%held)
        self%held       = 0_int64
        self%pbytes     = 0_int64
        self%nvox       = 0
        self%ntaps      = 0
        self%l_volume   = .false.
        self%l_moments  = .false.
        self%l_stale    = .false.
        self%loaded     = .false.
        self%room       = -1_int64
        self%peak_bound = 0_int64
        self%tile       = 0
    end subroutine drop

    subroutine kill( self )
        class(hhcnn_device_mlx), intent(inout) :: self
        if( associated(self%budget) ) call self%drop
        nullify(self%session, self%budget, self%traffic)
        self%held       = 0_int64
        self%loaded     = .false.
        self%room       = -1_int64
        self%peak_bound = 0_int64
        self%tile       = 0
    end subroutine kill

end module simple_hhcnn_device_mlx
