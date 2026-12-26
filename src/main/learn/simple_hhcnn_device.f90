!@descr: the students' network held on a device: its weights loaded once, a batch's logits and best rotations returned
! The host hands the network's shape as plain numbers and its weights as it holds them, then batches of packed
! tensors with their ring weights; the device returns every class's logit and the rotation that scored it. The
! size functions are what the device charges a tile and what a layout admits: one rule for both.
module simple_hhcnn_device
use, intrinsic :: iso_fortran_env, only: int64
implicit none

public :: hhcnn_device, hhcnn_net_shape, hhcnn_net_weights, hhcnn_blk_weights
public :: hhcnn_weight_bytes, hhcnn_forward_bytes, hhcnn_largest_bytes, hhcnn_forward_tile, hhcnn_even_tile
public :: hhcnn_train_bytes, hhcnn_train_tile
public :: HHCNN_NBLK
private

integer,        parameter :: HHCNN_NBLK  = 3       ! convolution blocks
integer(int64), parameter :: FLOAT_BYTES = 4_int64 ! the device computes in single precision

! The network's shape. planes 2: the complex ray, three taps along the angle and the first block normalised under
! the ring weights; planes 3: the ray beside its real transfer plane, one tap along the angle and the readout's
! first channel taken from the input. The readout: nread channels over kread ring bands (kb0:kb1 of the last
! block's rings each; the templates are stored for kread_max) to the angular order mread
type :: hhcnn_net_shape
    integer              :: pftsz = 0, nk = 0, nclasses = 0, planes = 2
    integer              :: cin(HHCNN_NBLK) = 0, cout(HHCNN_NBLK) = 0, nkin(HHCNN_NBLK) = 0, nkout(HHCNN_NBLK) = 0
    integer              :: nread = 0, kread = 0, kread_max = 0, mread = 0
    integer, allocatable :: kb0(:), kb1(:)
    logical              :: l_refl      = .true.  ! a class also scores the reflected map
    logical              :: l_lse       = .false. ! a class's logit is the log-sum-exp over its rotations, not the scaled maximum
    real                 :: gate_delta2 = 0.      ! the modulus gate's smoothing at zero
    real                 :: norm_eps    = 0.      ! the first block's normaliser: this share of the ring weights' band mean
    real                 :: adam_beta1  = 0., adam_beta2 = 0., adam_eps = 0. ! the optimiser's two decays and its floor
end type hhcnn_net_shape

! one block's kernels w(cout, 3 taps cin) (the input channel fastest, then the angle, then the ring) and gate bias
type :: hhcnn_blk_weights
    real, allocatable :: w(:,:), b(:)
end type hhcnn_blk_weights

! The weights as the host holds them: the blocks, the readout's pointwise map, the templates in the angular
! harmonic domain (part, channel, band, order, class), the scale. A network whose templates are the sections of a
! feature volume is trained on the volume: voxels(channel, voxel, part) with, for every ray of every class's
! section, the voxels it gathers and their weights for the real and for the imaginary part (taps: tap, angle,
! ring of the last block, class); the templates then follow the voxels
type :: hhcnn_net_weights
    type(hhcnn_blk_weights) :: blk(HHCNN_NBLK)
    real,    allocatable    :: wread(:,:), tmpl(:)
    real,    allocatable    :: voxels(:,:,:), tap_wr(:,:,:,:), tap_wi(:,:,:,:)
    integer, allocatable    :: tap_ids(:,:,:,:)
    real                    :: scale = 1.
end type hhcnn_net_weights

type, abstract :: hhcnn_device
    integer(int64) :: room       = -1_int64 ! the bytes a forward tile may take; below zero, no limit
    integer(int64) :: peak_bound = 0_int64  ! the charge of the largest tile run since the load
    integer        :: tile       = 0        ! the samples of each of the last pass's tiles
  contains
    procedure(load_port),    deferred :: load
    procedure(forward_port), deferred :: forward
    procedure(grad_port),    deferred :: gradient
    procedure(step_port),    deferred :: step
    procedure(fetch_port),   deferred :: fetch
    procedure(kill_port),    deferred :: kill
end type hhcnn_device

abstract interface
    ! the network's shape and weights onto the device; status 0, or a refusal with its reason
    subroutine load_port( self, shape, weights, status, message )
        import :: hhcnn_device, hhcnn_net_shape, hhcnn_net_weights
        class(hhcnn_device),           intent(inout) :: self
        type(hhcnn_net_shape),         intent(in)    :: shape
        type(hhcnn_net_weights),       intent(in)    :: weights
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine load_port
    ! n samples x(pftsz, nk, planes, n) with their ring weights g(nk, n): every class's logit and its best rotation
    ! (1..2 pftsz, the first of equals; negative where the reflected map scored it, the map's as ties go)
    subroutine forward_port( self, n, x, g, logits, rot, status, message )
        import :: hhcnn_device
        class(hhcnn_device),           intent(inout) :: self
        integer,                       intent(in)    :: n
        real,             contiguous,  intent(in)    :: x(:,:,:,:), g(:,:)
        real,             contiguous,  intent(out)   :: logits(:,:)
        integer,          contiguous,  intent(out)   :: rot(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine forward_port
    ! The gradient of a batch's loss with respect to every weight, summed over its n samples, in the weights'
    ! own record (the templates' or, for a network on a volume, the voxels'), with each sample's loss and the
    ! logits. The loss is the cross-entropy against the soft targets t(nclasses, n) and, with rotation targets
    ! tq(rotations and reflections, kq, n) of the classes tqc(kq, n) (0: none), theirs against the classes'
    ! posteriors over the rotations
    subroutine grad_port( self, n, x, g, t, grads, losses, logits, status, message, tq, tqc )
        import :: hhcnn_device, hhcnn_net_weights
        class(hhcnn_device),                    intent(inout) :: self
        integer,                                intent(in)    :: n
        real,             contiguous,           intent(in)    :: x(:,:,:,:), g(:,:), t(:,:)
        type(hhcnn_net_weights),                intent(inout) :: grads
        real,             contiguous,           intent(out)   :: losses(:), logits(:,:)
        integer,                                intent(out)   :: status
        character(len=:), allocatable,          intent(out)   :: message
        real,             contiguous, optional, intent(in)    :: tq(:,:,:)
        integer,          contiguous, optional, intent(in)    :: tqc(:,:)
    end subroutine grad_port
    ! One Adam step on the batch at rate lr, with decoupled decay wd on the kernels and the readout's map and the
    ! bias corrections bc1 and bc2 of the step's count; each sample's loss and the logits before the step
    subroutine step_port( self, n, x, g, t, lr, wd, bc1, bc2, losses, logits, status, message, tq, tqc )
        import :: hhcnn_device
        class(hhcnn_device),                    intent(inout) :: self
        integer,                                intent(in)    :: n
        real,             contiguous,           intent(in)    :: x(:,:,:,:), g(:,:), t(:,:)
        real,                                   intent(in)    :: lr, wd, bc1, bc2
        real,             contiguous,           intent(out)   :: losses(:), logits(:,:)
        integer,                                intent(out)   :: status
        character(len=:), allocatable,          intent(out)   :: message
        real,             contiguous, optional, intent(in)    :: tq(:,:,:)
        integer,          contiguous, optional, intent(in)    :: tqc(:,:)
    end subroutine step_port
    ! the weights as the device holds them, into arrays allocated to their shapes
    subroutine fetch_port( self, weights, status, message )
        import :: hhcnn_device, hhcnn_net_weights
        class(hhcnn_device),           intent(inout) :: self
        type(hhcnn_net_weights),       intent(inout) :: weights
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine fetch_port
    subroutine kill_port( self )
        import :: hhcnn_device
        class(hhcnn_device), intent(inout) :: self
    end subroutine kill_port
end interface

contains

    ! the taps along the angle
    pure integer function angular_taps( shape )
        type(hhcnn_net_shape), intent(in) :: shape
        angular_taps = merge(3, 1, shape%planes == 2)
    end function angular_taps

    ! the bytes that stay on the device with the network: its weights and the readout's constants
    pure integer(int64) function hhcnn_weight_bytes( shape ) result( nbytes )
        type(hhcnn_net_shape), intent(in) :: shape
        integer(int64) :: n
        integer        :: ib
        n = 0_int64
        do ib = 1, HHCNN_NBLK
            n = n + int(shape%cout(ib),int64) * (3 * angular_taps(shape) * shape%cin(ib) + 1)
        enddo
        n = n + int(shape%nread,int64) * shape%cout(HHCNN_NBLK) + 1
        n = n + 2_int64 * shape%nread * shape%kread_max * (shape%mread + 1) * shape%nclasses
        ! the harmonics of the half ring, the band means, the rotation grid's basis, the wrap's signs
        n = n + 4_int64 * shape%pftsz * (shape%mread + 1) + int(shape%nkout(HHCNN_NBLK),int64) * shape%kread
        n = n + 4_int64 * shape%pftsz * (shape%mread + 1) + 4
        nbytes = FLOAT_BYTES * n
    end function hhcnn_weight_bytes

    ! the elements one sample's forward pass may have live at once: every array of every layer, as if none were
    ! released before the logits are read
    pure integer(int64) function sample_elements( shape ) result( n )
        type(hhcnn_net_shape), intent(in) :: shape
        integer(int64) :: npos, sides
        integer        :: ib
        n = int(shape%pftsz,int64) * shape%nk * shape%planes + 3_int64 * shape%nk
        do ib = 1, HHCNN_NBLK
            npos = 2_int64 * shape%pftsz * shape%nkin(ib)
            ! the wrapped input, the taps a product gathers, the response before and after its gate with their
            ! squares, the modulus and its factor, the pooled rings
            n = n + int(shape%cin(ib),int64) * 2 * (shape%pftsz + 2) * shape%nkin(ib)
            n = n + 3_int64 * angular_taps(shape) * shape%cin(ib) * npos
            n = n + 4_int64 * shape%cout(ib) * npos
            n = n + int(shape%cout(ib),int64) * 2 * shape%pftsz * shape%nkout(ib)
        enddo
        ! the readout map before and after its bands, its spectrum, the classes' products, the scores
        n = n + 2_int64 * shape%nread * shape%pftsz * (shape%nkout(HHCNN_NBLK) + 2 * shape%kread)
        n = n + 4_int64 * shape%nread * shape%kread * (shape%mread + 1)
        n = n + 16_int64 * (shape%mread + 1) * shape%nclasses
        sides = merge(2_int64, 1_int64, shape%l_refl)
        n = n + 3_int64 * sides * 2 * shape%pftsz * shape%nclasses
        n = n + 6_int64 * shape%nclasses
    end function sample_elements

    ! the bytes a forward tile of nb samples is charged
    pure integer(int64) function hhcnn_forward_bytes( shape, nb ) result( nbytes )
        type(hhcnn_net_shape), intent(in) :: shape
        integer,               intent(in) :: nb
        nbytes = FLOAT_BYTES * sample_elements(shape) * max(0, nb)
    end function hhcnn_forward_bytes

    ! the largest single array of a forward tile of nb samples (bytes): the scores of every class at every rotation,
    ! or a block's response
    pure integer(int64) function hhcnn_largest_bytes( shape, nb ) result( nbytes )
        type(hhcnn_net_shape), intent(in) :: shape
        integer,               intent(in) :: nb
        integer(int64) :: n
        integer        :: ib
        n = 2_int64 * shape%pftsz * shape%nclasses
        do ib = 1, HHCNN_NBLK
            n = max(n, 2_int64 * shape%pftsz * shape%nkin(ib) * max(shape%cout(ib), 3 * angular_taps(shape) * shape%cin(ib)))
        enddo
        nbytes = FLOAT_BYTES * n * max(0, nb)
    end function hhcnn_largest_bytes

    ! The samples of a forward tile for a batch of n: the most whose charge is within room and whose largest array is
    ! within largest (either below zero: no limit); 0 where one sample does not fit
    pure integer function hhcnn_forward_tile( shape, n, room, largest ) result( nb )
        type(hhcnn_net_shape), intent(in) :: shape
        integer,               intent(in) :: n
        integer(int64),        intent(in) :: room, largest
        integer(int64) :: most
        nb = max(0, n)
        if( nb == 0 ) return
        most = int(nb,int64)
        if( room >= 0_int64 )    most = min(most, room / hhcnn_forward_bytes(shape, 1))
        if( largest >= 0_int64 ) most = min(most, largest / hhcnn_largest_bytes(shape, 1))
        nb = int(most)
    end function hhcnn_forward_tile

    ! what a training step holds whatever its tile: the gradients, the step's weights and both moments in flight,
    ! and for a network on a volume of nvox voxels gathered through ntaps taps a ray the gathered sections and
    ! their adjoint
    pure integer(int64) function train_fixed_bytes( shape, nvox, ntaps ) result( nbytes )
        type(hhcnn_net_shape), intent(in) :: shape
        integer,               intent(in) :: nvox, ntaps
        integer(int64) :: gather
        gather = 0_int64
        if( nvox > 0 ) gather = 4_int64 * shape%nread * shape%pftsz * shape%nkout(HHCNN_NBLK) * shape%nclasses * max(1, ntaps) &
            &+ 8_int64 * shape%nread * nvox
        nbytes = 4_int64 * hhcnn_weight_bytes(shape) + FLOAT_BYTES * gather
    end function train_fixed_bytes

    ! The bytes a training step is charged while it differentiates a tile of nb samples: the forward pass's arrays
    ! kept for the backward pass and the backward pass's own, beside what the step holds whatever its tile
    pure integer(int64) function hhcnn_train_bytes( shape, nb, nvox, ntaps ) result( nbytes )
        type(hhcnn_net_shape), intent(in) :: shape
        integer,               intent(in) :: nb, nvox, ntaps
        nbytes = 3_int64 * hhcnn_forward_bytes(shape, nb) + train_fixed_bytes(shape, nvox, ntaps)
    end function hhcnn_train_bytes

    ! the samples of a training tile for a batch of n: the most whose charge is within room (below zero: no
    ! limit); 0 where one sample does not fit
    pure integer function hhcnn_train_tile( shape, n, nvox, ntaps, room ) result( nb )
        type(hhcnn_net_shape), intent(in) :: shape
        integer,               intent(in) :: n, nvox, ntaps
        integer(int64),        intent(in) :: room
        integer(int64) :: left
        nb = max(0, n)
        if( nb == 0 .or. room < 0_int64 ) return
        left = room - train_fixed_bytes(shape, nvox, ntaps)
        nb   = 0
        if( left > 0_int64 ) nb = int(min(int(n,int64), left / (3_int64 * hhcnn_forward_bytes(shape, 1))))
    end function hhcnn_train_tile

    ! the tile a batch of n is cut into when at most `most` samples fit: the smallest that covers the batch in as
    ! few tiles, so that every tile of the batch has one size
    pure integer function hhcnn_even_tile( n, most ) result( nb )
        integer, intent(in) :: n, most
        integer :: ntiles
        nb = 0
        if( n < 1 .or. most < 1 ) return
        ntiles = (n + most - 1) / most
        nb     = (n + ntiles - 1) / ntiles
    end function hhcnn_even_tile

end module simple_hhcnn_device
