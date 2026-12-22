!@descr: the nonuniform filter's port to a device: what the candidates, costs, label field and composition ask of a GPU
! The filter's host code hands one object of this type the pair and the bank's plain numbers and reads back the
! level labels, the Potts weight, the costs and the composed pair. Plain arrays of default kinds: no name of a host class and none of a GPU library.
module simple_nu_filter_device
use, intrinsic :: iso_fortran_env, only: int64
use simple_gpu_array_device,       only: gpu_array
implicit none

public :: nu_filter_device, nu_filter_device_bytes, nu_filter_device_fit
public :: NU_FIT_OK, NU_FIT_COUNTER, NU_FIT_BUFFER, NU_FIT_ROOM, NU_DEVICE_LABELS, NU_SOFTEN_UNSETTLED
private

! the most labels a bank holds: the ladder's eight rungs and the auxiliary pair
integer, parameter :: NU_DEVICE_LABELS = 9

! nu_filter_device_fit's verdicts: the bank fits; its bytes would overflow the counter; a volume's spectrum exceeds the
! largest buffer; the bank exceeds the room
integer,        parameter :: NU_FIT_OK = 0, NU_FIT_COUNTER = 1, NU_FIT_BUFFER = 2, NU_FIT_ROOM = 3
! the volumes of a box the device holds beside its labels' candidates: the raw and tapered pair, the two spectra (as
! four volumes), the support and its smoothing norm, the level loop's incumbent, challenger and two passes' scratch
integer(int64), parameter :: NU_WORK_VOLUMES     = 14_int64
integer(int64), parameter :: NU_MAX_SIDE         = 100000_int64
! soften's status when the corner's reach did not settle in the rounds the device allows
integer,        parameter :: NU_SOFTEN_UNSETTLED = 2

type, abstract :: nu_filter_device
  contains
    procedure(bank_port),     deferred :: bank
    procedure(levels_port),   deferred :: levels
    procedure(compose_port),  deferred :: compose
    procedure(soften_port),   deferred :: soften
    procedure(describe_port), deferred :: describe
    procedure(kill_port),     deferred :: kill
end type nu_filter_device

abstract interface

    ! The bank of nlab labels from the pair even, odd (box n, real space) over the support lmask: label l <= nrung is
    ! the pair even_tap, odd_tap low-passed by wtabs(sh,l) at Fourier shell sh = nint(|(h,k,l)|) of its transform
    ! (scaled by 1/n**3 forward, not back), label nrung+1 (when nlab > nrung) the pair aux_even, aux_odd as given.
    ! Each label's cost on the support is min(((even - odd_l)**2 + (even_l - odd)**2) / (2 sigma0**2), cap), 0
    ! outside; its own cost is that smoothed by the tent of radii(l) and divided by the tent of the support (cap where
    ! the norm vanishes, huge outside). The device keeps the candidates and both costs for levels and compose.
    ! kept_even, kept_odd: the pair even, odd as another device left it on the GPU, taken instead of an upload
    ! after a check against the host's; status is not zero for a kept array that is not the pair's
    subroutine bank_port( self, even, odd, even_tap, odd_tap, lmask, wtabs, nrung, radii, sigma0, cap, status, message, &
        &aux_even, aux_odd, kept_even, kept_odd )
        import :: nu_filter_device, gpu_array
        class(nu_filter_device),       intent(inout) :: self
        real,                          intent(in)    :: even(:,:,:), odd(:,:,:), even_tap(:,:,:), odd_tap(:,:,:)
        logical,                       intent(in)    :: lmask(:,:,:)
        real,                          intent(in)    :: wtabs(0:,:), radii(:), sigma0, cap
        integer,                       intent(in)    :: nrung
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        real,             optional,    intent(in)    :: aux_even(:,:,:), aux_odd(:,:,:)
        class(gpu_array), optional,    intent(in)    :: kept_even, kept_odd
    end subroutine bank_port

    ! The level labels on the support (1 outside): coarse to fine, label l replaces the incumbent where its own cost is
    ! strictly below the incumbent's raw cost smoothed at l's radius; mean_gap, the mean gap between the best and
    ! second own costs over the support (summed on the host in double), which the caller scales to the Potts weight;
    ! each label's own and raw cost at the support's voxels in mask order (the first index fastest), own(voxel, label),
    ! raw(voxel, label)
    subroutine levels_port( self, labels, mean_gap, own, raw, status, message )
        import :: nu_filter_device
        class(nu_filter_device),       intent(inout) :: self
        integer,                       intent(out)   :: labels(:,:,:)
        real,                          intent(out)   :: mean_gap
        real,                          intent(out)   :: own(:,:), raw(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine levels_port

    ! The composed pair from soft, a label coordinate a voxel (1 outside the support): label 1's candidate, then for
    ! each label l from 2 the voxel's value is l's where int(soft) = l, and blended (1-f) x itself + f x l's where
    ! int(soft) = l-1 with fraction f = soft - int(soft) above zero
    subroutine compose_port( self, soft, even, odd, status, message )
        import :: nu_filter_device
        class(nu_filter_device),       intent(inout) :: self
        real,                          intent(in)    :: soft(:,:,:)
        real,                          intent(out)   :: even(:,:,:), odd(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine compose_port

    ! The passes that make a soft envelope of the binary field core (a cube). With fill, the voxels the corner
    ! (1,1,1) cannot reach through background by steps to any of its 26 neighbours join the field (a corner that is of
    ! the field fills nothing). A voxel within grow voxels of the field joins it. Outside the grown field a voxel at
    ! squared distance d2 (voxels) takes weights(d2+1), 0 beyond edge; soft is 1 on the grown field. weights holds
    ! edge**2 + 1 values. status NU_SOFTEN_UNSETTLED: the reach did not settle and soft is not set, the caller's own
    ! passes are due. The passes work within the bank's working volumes and may run while a bank is held
    subroutine soften_port( self, core, fill, grow, edge, weights, soft, status, message )
        import :: nu_filter_device
        class(nu_filter_device),       intent(inout) :: self
        logical,                       intent(in)    :: core(:,:,:), fill
        integer,                       intent(in)    :: grow, edge
        real,                          intent(in)    :: weights(:)
        real,                          intent(out)   :: soft(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
    end subroutine soften_port

    function describe_port( self ) result( line )
        import :: nu_filter_device
        class(nu_filter_device), intent(in) :: self
        character(len=:), allocatable :: line
    end function describe_port

    subroutine kill_port( self )
        import :: nu_filter_device
        class(nu_filter_device), intent(inout) :: self
    end subroutine kill_port

end interface

contains

    ! the device bytes of a bank of nlab labels at box n: each label's candidate pair and its raw and own costs, and
    ! the working volumes; 0 for sizes the counter cannot hold
    pure integer(int64) function nu_filter_device_bytes( n, nlab ) result( nbytes )
        integer, intent(in) :: n, nlab
        integer(int64) :: vol
        nbytes = 0_int64
        if( n < 1 .or. nlab < 1 .or. int(n, int64) > NU_MAX_SIDE ) return
        vol    = 4_int64 * int(n, int64)**3
        nbytes = vol * (4_int64 * int(nlab, int64) + NU_WORK_VOLUMES)
    end function nu_filter_device_bytes

    ! Whether a bank of nlab labels at box n fits: one volume's complex spectrum within the largest buffer, the bank
    ! within room; a negative limit is unknown and refuses nothing. need: the bank's bytes
    pure subroutine nu_filter_device_fit( n, nlab, room, largest, status, need )
        integer,        intent(in)  :: n, nlab
        integer(int64), intent(in)  :: room, largest
        integer,        intent(out) :: status
        integer(int64), intent(out) :: need
        need   = nu_filter_device_bytes(n, nlab)
        status = NU_FIT_COUNTER
        if( need <= 0_int64 ) return
        status = NU_FIT_BUFFER
        if( largest >= 0_int64 .and. 8_int64 * (int(n, int64)/2_int64 + 1_int64) * int(n, int64)**2 > largest ) return
        status = NU_FIT_ROOM
        if( room >= 0_int64 .and. need > room ) return
        status = NU_FIT_OK
    end subroutine nu_filter_device_fit

end module simple_nu_filter_device
