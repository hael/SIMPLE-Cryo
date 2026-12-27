!@descr: a pass's particles on the GPU: their preparation, the observations kept for the insertion, and the insertion of a half set
! One object a pass, made by the pass's GPU object or by a reconstruction of its own. A batch goes up once, as raw
! images or as the spectra the process keeps; the polar transforms stay in holders for the batch in hand, the observations for the pass's insertion
! while the device's share has room. The insertion takes kept observations where they are and prepares the others
! again.
module simple_matcher_gpu_ptcls
use, intrinsic :: iso_fortran_env,    only: int64
use simple_defs,                      only: PI, COSMSKHALFWIDTH, MAXIMGBATCHSZ
use simple_error,                     only: simple_exception
use simple_builder,                   only: builder
use simple_cavg_sum_device,           only: cavg_sum_device, cavg_sum_setup, cavg_sum_grid_bytes
use simple_cavg_sum_device_factory,   only: make_cavg_sum_device
use simple_ctf,                       only: ctf
use simple_gpu_array_device,          only: gpu_array
use simple_allocation_record,         only: allocation_record
use simple_compute_route,             only: compute_route
use simple_defs,                      only: logfhandle
use simple_gpu_budget,                only: gpu_budget, gpu_share_count
use simple_gpu_device,                only: gpu_session
use simple_gpu_open,                  only: open_gpu_route
use simple_gpu_traffic,               only: gpu_traffic
use simple_image,                     only: image
use simple_matcher_2Dprep,            only: ptcl_on_disk
use simple_matcher_ptcl_io,           only: ptcl_read_session, pass_spectra, take_records
use simple_parameters,                only: parameters
use simple_ptcl_prep_device,          only: ptcl_prep_device, ptcl_prep_setup, PREP_NSCALARS, PREP_SC_SHX, PREP_SC_SHY, PREP_SC_WL,&
    &PREP_SC_CS, PREP_SC_DFSUM, PREP_SC_DFDIFF, PREP_SC_ANGAST, PREP_SC_PHSHIFT, PREP_SC_AMP, PREP_SC_CTF, PREP_SC_MSK,&
    &PREP_SC_NOISE, PREP_CTF_NONE, PREP_CTF_SIGN, PREP_CTF_ABS
use simple_ptcl_prep_device_factory,  only: make_ptcl_prep_device
use simple_rec_insert_device,         only: rec_insert_device, rec_insert_setup
use simple_rec_insert_device_factory, only: make_rec_insert_device
use simple_reconstructor,             only: reconstructor
use simple_type_defs,                 only: ctfparams, ctfvars, CTFFLAG_NO, CTFFLAG_YES
implicit none

public :: gpu_ptcl_flow, ptcl_upload_host_bytes
private
#include "simple_local_flags.inc"

! a shift of the alignment image below this (cropped pixels, either axis) is not applied, as the host's chain
real, parameter :: PREP_SHIFT_THRESHOLD = 0.001

! a batch's observations on the device
type :: kept_obs
    class(gpu_array), allocatable :: obs
end type kept_obs

type :: gpu_ptcl_flow
    private
    type(gpu_budget),         pointer     :: budget  => null() ! the pass's
    type(gpu_traffic),        pointer     :: traffic => null() ! the pass's
    type(gpu_session),        pointer     :: session => null() ! the pass's: its cache limit follows what is kept
    type(gpu_budget),         allocatable :: own_budget        ! of a reconstruction outside a matcher pass
    type(gpu_traffic),        allocatable :: own_traffic
    type(gpu_session),        allocatable :: own_session       ! of a reconstruction outside a matcher pass
    class(ptcl_prep_device),  allocatable :: prep
    class(rec_insert_device), allocatable :: insert
    class(cavg_sum_device),   allocatable :: sums              ! a 2D pass's class sums, in place of the insertion
    class(gpu_array),         allocatable :: pft, ctf          ! the batch in hand
    class(gpu_array),         allocatable :: obs               ! its observations, for a 2D pass's class sums
    type(kept_obs),           allocatable :: kept(:)           ! the pass's batches whose observations stay
    integer,                  allocatable :: kept_batch(:)     ! by particle: its batch in kept (0: none)
    integer,                  allocatable :: kept_slot(:)      ! by particle: its place in that batch, from 1
    integer(int64)                        :: kept_bytes = 0_int64
    integer                               :: nkept = 0, nrefused = 0
    integer                               :: box = 0, box_crop = 0, pftsz = 0, nk = 0, kfrom = 0, nheld = 0
    logical                               :: exists = .false., loaded = .false.
    logical                               :: l_keep = .false.  ! the pass inserts: a batch's observations are kept
    logical                               :: l_sums = .false.  ! a 2D pass: each batch's observations go into the class sums
  contains
    procedure          :: new
    procedure          :: new_alone
    procedure          :: load
    procedure          :: keep_obs
    procedure          :: keeps
    procedure          :: held_bytes
    procedure          :: crop_batch
    procedure          :: prepare_batch
    procedure          :: batch_in_hand
    procedure          :: insert_half
    procedure          :: open_sums
    procedure          :: add_sums
    procedure          :: fetch_sums
    procedure          :: sums_line
    procedure          :: drop_obs
    procedure          :: kept_count
    procedure          :: write_bench
    procedure          :: kill
    procedure, private :: numbers
    procedure, private :: raw_batch
    procedure, private :: prepare_from
end type gpu_ptcl_flow

contains

    ! the two devices within budget's share, counting on traffic, inside the pass's session (which holds the GPU and
    ! outlives them); status 0, or message says why not
    subroutine new( self, session, budget, traffic, status, message, l_class_sums )
        class(gpu_ptcl_flow),           intent(inout) :: self
        type(gpu_session), target,      intent(inout) :: session
        type(gpu_budget),  target,      intent(inout) :: budget
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        logical,           optional,    intent(in)    :: l_class_sums ! a 2D pass: the class sums' device, no insertion
        call self%kill
        self%session => session
        self%budget  => budget
        self%traffic => traffic
        if( present(l_class_sums) ) self%l_sums = l_class_sums
        call make_ptcl_prep_device(budget, traffic, self%prep, status, message)
        if( self%l_sums )then
            if( status == 0 ) call make_cavg_sum_device(budget, traffic, self%sums, status, message)
        else
            if( status == 0 ) call make_rec_insert_device(budget, traffic, self%insert, status, message)
        endif
        if( status /= 0 )then
            call self%kill
            return
        endif
        self%exists = .true.
    end subroutine new

    ! The flow of a reconstruction outside a matcher pass, with a budget and traffic of its own: where the key asks
    ! for the GPU (a planned part on a CPU lane never does) and the node has one, the devices are made and loaded
    ! for observations alone. status 0: ready; otherwise nothing is held and message says why (empty: the key did
    ! not ask). A key that requires the GPU stops where it cannot be had
    subroutine new_alone( self, params, build, status, message )
        use simple_gpu_budget,        only: gpu_cache_cap
        use simple_rec_insert_device, only: rec_insert_work_bytes
        class(gpu_ptcl_flow), target,      intent(inout) :: self
        class(parameters),                 intent(in)    :: params
        class(builder),                    intent(in)    :: build
        integer,                           intent(out)   :: status
        character(len=:),     allocatable, intent(out)   :: message
        type(allocation_record) :: alloc
        type(compute_route)     :: route
        character(len=:), allocatable :: key
        real           :: ring(2,4,1)
        integer(int64) :: cache_cap, share
        integer        :: alloc_status, nshare
        call self%kill
        status  = 1
        message = ''
        if( trim(params%oritype) /= 'ptcl3D' ) return
        key          = trim(params%mlx)
        nshare       = gpu_share_count(params%nparts, params%ncunits)
        cache_cap    = -1_int64
        share        = 0_int64
        alloc_status = 1
        if( params%l_distr_worker ) call alloc%read_part(alloc_status)
        ! a planned part takes the key as the pass does (yes stops where the GPU cannot be had); a CPU lane none
        if( alloc_status == 0 )then
            if( .not. alloc%is_gpu() ) key = 'no'
            nshare    = gpu_share_count(params%nparts, alloc%gpu_lanes())
            cache_cap = alloc%cache_bytes()
            share     = alloc%device_bytes()
        endif
        if( key == 'no' ) return
        allocate(self%own_budget, self%own_traffic)
        call self%own_traffic%new
        call open_gpu_route(key, .true., nshare, route, self%own_budget, self%own_traffic, cache_cap=cache_cap, &
            &share_bytes=share)
        if( route%refused() ) THROW_HARD(route%why())
        if( .not. route%on_gpu() )then
            message = route%describe()
            call self%kill
            return
        endif
        ! A child given only its lane layout has no allocation record. Use the planner's insertion cache allowance.
        if( cache_cap < 0_int64 ) call self%own_budget%cap_cache(gpu_cache_cap(rec_insert_work_bytes(params%box_crop)))
        allocate(self%own_session)
        call self%own_session%new(status, message)
        if( status == 0 ) call make_ptcl_prep_device(self%own_budget, self%own_traffic, self%prep, status, message)
        if( status == 0 ) call make_rec_insert_device(self%own_budget, self%own_traffic, self%insert, status, message)
        if( status == 0 )then
            self%session => self%own_session
            self%budget  => self%own_budget
            self%traffic => self%own_traffic
            self%exists  = .true.
            ! no rings are read: one shell of four angles
            ring = reshape([0., -2., 2., 0., 0., 2., -2., 0.], [2,4,1])
            call self%load(params, build, 2, ring, status, message)
        endif
        if( status /= 0 )then
            if( route%required() ) THROW_HARD('the particles'' devices refused the reconstruction: '//message)
            call self%kill
        endif
    end subroutine new_alone

    ! The pass's geometry on the preparation's device: the boxes, the masks' noise regions and the rings (2, pftsz,
    ! shells from kfrom) in Fourier pixels of the cropped box; a reconstruction without rings hands one shell.
    ! What an earlier pass kept is dropped
    subroutine load( self, params, build, kfrom, rings, status, message )
        class(gpu_ptcl_flow),          intent(inout) :: self
        class(parameters),             intent(in)    :: params
        class(builder),                intent(in)    :: build
        integer,                       intent(in)    :: kfrom
        real,                          intent(in)    :: rings(:,:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        type(ptcl_prep_setup) :: setup
        integer               :: n2
        status  = 1
        message = 'the particles'' devices were not made'
        if( .not. self%exists ) return
        call self%drop_obs
        self%loaded = .false.
        n2 = params%box * params%box
        setup%box      = params%box
        setup%box_crop = params%box_crop
        setup%kfrom    = kfrom
        setup%edge     = nint(COSMSKHALFWIDTH)
        setup%rings    = rings
        allocate(setup%noise(n2,2), source=1.)
        setup%noise(:,1) = merge(0., 1., reshape(build%lmsk(:,:,1), [n2]))
        if( allocated(build%lmsk_box) ) setup%noise(:,2) = merge(0., 1., reshape(build%lmsk_box(:,:,1), [n2]))
        call self%prep%load(setup, status, message)
        if( status /= 0 ) return
        self%box      = params%box
        self%box_crop = params%box_crop
        self%pftsz    = size(rings,2)
        self%nk       = size(rings,3)
        self%kfrom    = kfrom
        allocate(self%kept_batch(build%spproj_field%get_noris()), self%kept_slot(build%spproj_field%get_noris()), source=0)
        self%loaded = .true.
    end subroutine load

    ! whether the pass's batches keep their observations for an insertion
    subroutine keep_obs( self, l_keep )
        class(gpu_ptcl_flow), intent(inout) :: self
        logical,              intent(in)    :: l_keep
        self%l_keep = l_keep
    end subroutine keep_obs

    logical function keeps( self )
        class(gpu_ptcl_flow), intent(in) :: self
        keeps = self%l_keep
    end function keeps

    ! the bytes a prepared batch of n particles holds on the device; none without a loaded preparation
    integer(int64) function held_bytes( self, n )
        class(gpu_ptcl_flow), intent(in) :: self
        integer,              intent(in) :: n
        held_bytes = 0_int64
        if( allocated(self%prep) ) held_bytes = self%prep%held_bytes(n)
    end function held_bytes

    ! a particle's numbers for the preparation: l_align, the alignment image's shift and the mask of its search
    ! (noted for the observation); otherwise the observation's noted mask alone
    subroutine numbers( self, params, build, iptcl, l_align, sc )
        class(gpu_ptcl_flow), intent(in)    :: self
        class(parameters),    intent(in)    :: params
        class(builder),       intent(inout) :: build
        integer,              intent(in)    :: iptcl
        logical,              intent(in)    :: l_align
        real,                 intent(out)   :: sc(PREP_NSCALARS)
        type(ctf)       :: tfun
        type(ctfparams) :: ctfparms
        type(ctfvars)   :: cv
        real            :: crop, shvec(2)
        logical         :: l_box
        sc   = 0.
        crop = real(self%box_crop) / real(self%box)
        if( l_align )then
            l_box = ptcl_on_disk(params, build, iptcl)
            call build%note_obs_mask(iptcl, l_box)
            shvec = -[build%spproj_field%get(iptcl, 'x'), build%spproj_field%get(iptcl, 'y')] * crop
            if( abs(shvec(1)) > PREP_SHIFT_THRESHOLD .or. abs(shvec(2)) > PREP_SHIFT_THRESHOLD )then
                sc(PREP_SC_SHX) = shvec(1) * 2. * PI / real(self%box_crop)
                sc(PREP_SC_SHY) = shvec(2) * 2. * PI / real(self%box_crop)
            endif
        else
            l_box = build%obs_on_box(iptcl)
        endif
        sc(PREP_SC_MSK)   = merge(params%msk_box_crop, params%msk_crop, l_box)
        sc(PREP_SC_NOISE) = merge(1., 0., l_box)
        sc(PREP_SC_CTF)   = PREP_CTF_NONE
        ctfparms = build%spproj%get_ctfparams(params%oritype, iptcl)
        if( ctfparms%ctfflag /= CTFFLAG_NO )then
            tfun = ctf(ctfparms%smpd / crop, ctfparms%kv, ctfparms%cs, ctfparms%fraca)
            call tfun%init(ctfparms%dfx, ctfparms%dfy, ctfparms%angast)
            cv = tfun%get_ctfvars(ctfparms%phshift)
            sc(PREP_SC_WL)      = cv%wl
            sc(PREP_SC_CS)      = 0.5 * cv%wl * cv%wl * cv%cs
            sc(PREP_SC_DFSUM)   = cv%dfx + cv%dfy
            sc(PREP_SC_DFDIFF)  = cv%dfx - cv%dfy
            sc(PREP_SC_ANGAST)  = cv%angast
            sc(PREP_SC_PHSHIFT) = cv%phshift
            sc(PREP_SC_AMP)     = cv%amp_contr_const
            sc(PREP_SC_CTF)     = merge(PREP_CTF_SIGN, PREP_CTF_ABS, ctfparms%ctfflag == CTFFLAG_YES)
        endif
    end subroutine numbers

    ! the n raw images as one array
    subroutine raw_batch( self, n, imgs, raw )
        class(gpu_ptcl_flow), intent(in)    :: self
        integer,              intent(in)    :: n
        class(image),         intent(inout) :: imgs(n)
        real, allocatable,    intent(out)   :: raw(:,:,:)
        real, pointer :: rmat(:,:,:)
        integer :: i
        allocate(raw(self%box,self%box,n))
        !$omp parallel do default(shared) private(i,rmat) schedule(static) proc_bind(close)
        do i = 1, n
            call imgs(i)%get_rmat_ptr(rmat)
            raw(:,:,i) = rmat(1:self%box,1:self%box,1)
        enddo
        !$omp end parallel do
    end subroutine raw_batch

    ! the host bytes a particle of a batch takes on its way to the device and back as spectra: its raw image as raw_batch
    ! copies it, and its crop, or with l_both that of either noise region
    pure integer(int64) function ptcl_upload_host_bytes( box, box_crop, l_both )
        integer, intent(in) :: box, box_crop
        logical, intent(in) :: l_both
        ptcl_upload_host_bytes = 4_int64 * int(box, int64)**2 + &
            &merge(2_int64, 1_int64, l_both) * 8_int64 * int(box_crop / 2 + 1, int64) * int(box_crop, int64)
    end function ptcl_upload_host_bytes

    ! Raw images (unnormalised, in real space) as normalised, cropped, unshifted spectra on the host, the noise region
    ! the box's where l_region; others: those of the other region, from the same images sent once. A refusal stops
    subroutine crop_batch( self, n, imgs, l_region, planes, others )
        class(gpu_ptcl_flow), intent(inout) :: self
        integer,              intent(in)    :: n
        class(image),         intent(inout) :: imgs(n)
        logical,              intent(in)    :: l_region(n)
        complex,              intent(inout) :: planes(:,:,:)
        complex, optional,    intent(inout) :: others(:,:,:)
        character(len=:), allocatable :: message
        real,             allocatable :: raw(:,:,:)
        integer :: status
        if( .not. self%loaded ) THROW_HARD('no pass is loaded on the particles'' devices; gpu_ptcl_flow%crop_batch')
        call self%raw_batch(n, imgs, raw)
        call self%prep%crop(n, raw, l_region, planes, status, message, others)
        if( status /= 0 )then
            message = 'the preparation''s device refused a batch''s crop: '//message
            THROW_HARD(message)
        endif
    end subroutine crop_batch

    ! the device's preparation of the particles pinds: from their raw images imgs, or without them from the spectra
    ! the pass keeps
    subroutine prepare_from( self, params, build, n, pinds, l_align, l_obs, pft, ctf, obs, powers, status, message, imgs )
        class(gpu_ptcl_flow),          intent(inout) :: self
        class(parameters),             intent(in)    :: params
        class(builder),                intent(inout) :: build
        integer,                       intent(in)    :: n, pinds(n)
        logical,                       intent(in)    :: l_align, l_obs
        class(gpu_array), allocatable, intent(inout) :: pft, ctf, obs
        real,                          intent(out)   :: powers(:,:)
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        class(image),     optional,    intent(inout) :: imgs(n)
        real,    allocatable :: raw(:,:,:), scalars(:,:)
        complex, allocatable :: planes(:,:,:)
        integer :: i
        allocate(scalars(PREP_NSCALARS,n))
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i = 1, n
            call self%numbers(params, build, pinds(i), l_align, scalars(:,i))
        enddo
        !$omp end parallel do
        if( present(imgs) )then
            call self%raw_batch(n, imgs, raw)
            call self%prep%prepare(n, raw, scalars, l_obs, pft, ctf, obs, powers, status, message)
        else
            allocate(planes(self%box_crop/2+1,self%box_crop,n))
            call pass_spectra%get_planes(pinds, planes)
            call self%prep%prepare_spectra(n, planes, scalars, l_obs, pft, ctf, obs, powers, status, message)
        endif
    end subroutine prepare_from

    ! A batch prepared on the device, from its raw images imgs (unnormalised, in real space) or without them from the
    ! spectra the pass keeps: its transforms and transfer magnitudes are the batch in hand, powers (shells, n) each
    ! particle's power a shell. With l_keep its observations stay for the insertion while the share has room
    subroutine prepare_batch( self, params, build, n, pinds, l_keep, powers, imgs )
        class(gpu_ptcl_flow),   intent(inout) :: self
        class(parameters),      intent(in)    :: params
        class(builder),         intent(inout) :: build
        integer,                intent(in)    :: n, pinds(n)
        logical,                intent(in)    :: l_keep
        real,                   intent(out)   :: powers(:,:)
        class(image), optional, intent(inout) :: imgs(n)
        class(gpu_array), allocatable :: obs
        type(kept_obs),   allocatable :: grown(:)
        character(len=:), allocatable :: message
        integer(int64) :: room
        integer        :: status, i
        if( .not. self%loaded ) THROW_HARD('no pass is loaded on the particles'' devices; gpu_ptcl_flow%prepare_batch')
        ! an absent imgs stays absent in the call
        call self%prepare_from(params, build, n, pinds, .true., l_keep .or. self%l_sums, self%pft, self%ctf, obs, powers, status,&
            &message, imgs)
        if( status /= 0 )then
            message = 'the preparation''s device refused a batch: '//message
            THROW_HARD(message)
        endif
        self%nheld = n
        if( self%l_sums )then
            ! the batch's observations stay until its poses have gone into the class sums
            if( allocated(self%obs) )then
                call self%obs%kill
                deallocate(self%obs)
            endif
            call move_alloc(obs, self%obs)
            return
        endif
        if( .not. l_keep ) return
        ! kept while the share holds it beside what is resident and the work in flight
        room = self%budget%share_bytes() - self%budget%resident_bytes() - self%budget%work_bytes()
        if( obs%nbytes > room )then
            self%nrefused = self%nrefused + 1
            call obs%kill
            deallocate(obs)
            return
        endif
        if( .not. allocated(self%kept) ) allocate(self%kept(64))
        if( self%nkept == size(self%kept) )then
            allocate(grown(2 * size(self%kept)))
            do i = 1, self%nkept
                call move_alloc(self%kept(i)%obs, grown(i)%obs)
            enddo
            call move_alloc(grown, self%kept)
        endif
        self%nkept = self%nkept + 1
        call self%budget%hold_resident(obs%nbytes)
        self%kept_bytes = self%kept_bytes + obs%nbytes
        call self%session%set_cache_limit(self%budget%cache_bytes(), obs%nbytes, self%traffic)
        call move_alloc(obs, self%kept(self%nkept)%obs)
        do i = 1, n
            self%kept_batch(pinds(i)) = self%nkept
            self%kept_slot(pinds(i))  = i
        enddo
    end subroutine prepare_batch

    ! the holders of the batch in hand (not associated: none), the particles they hold and their shells
    subroutine batch_in_hand( self, pft, ctf, n, nk )
        class(gpu_ptcl_flow), target,  intent(in)  :: self
        class(gpu_array),     pointer, intent(out) :: pft, ctf
        integer,                       intent(out) :: n, nk
        pft => null()
        ctf => null()
        n   = 0
        nk  = self%nk
        if( .not. allocated(self%pft) .or. .not. allocated(self%ctf) ) return
        pft => self%pft
        ctf => self%ctf
        n   = self%nheld
    end subroutine batch_in_hand

    ! The poses set in recop (its particles pinds first, then the extra entries; pose_ptcl gives each pose's
    ! place in pinds) inserted on the device and added to recop's open accumulators: kept observations where they
    ! are, the others prepared again from the spectra the pass keeps, or from their images, read through rsess
    subroutine insert_half( self, params, build, rsess, pinds, pose_ptcl, recop )
        use simple_gpu_budget,        only: gpu_cache_cap
        use simple_rec_insert_device, only: rec_insert_fold_bytes, rec_insert_lattice_bytes
        class(gpu_ptcl_flow),     intent(inout) :: self
        class(parameters),        intent(in)    :: params
        class(builder),           intent(inout) :: build
        class(ptcl_read_session), intent(inout) :: rsess
        integer,                  intent(in)    :: pinds(:), pose_ptcl(:)
        class(reconstructor),     intent(inout) :: recop
        class(gpu_array), allocatable :: obs, pft_unused, ctf_unused
        type(rec_insert_setup) :: setup
        character(len=:), allocatable :: message
        real,             allocatable :: ps(:,:), rots(:,:,:), half(:,:,:,:), powers(:,:)
        integer(int64) :: work
        integer, allocatable :: ipose(:), iplane(:), miss(:), where_miss(:), batch_of(:)
        integer :: status, n, npose, ib, p, np, i, i0, i1, nb, nmiss, boxpd
        if( .not. self%loaded ) THROW_HARD('no pass is loaded on the particles'' devices; gpu_ptcl_flow%insert_half')
        n     = size(pinds)
        npose = size(pose_ptcl)
        if( npose < 1 ) return
        call recop%insert_setup(setup)
        ! The match's freed buffers do not serve the insertion: the cache is cut to what the share leaves beside the kept
        ! observations and the lattice, with room for the dense fold when MLX frees it
        work = rec_insert_lattice_bytes(setup%r)
        call self%session%set_cache_limit(self%budget%cache_beside(work, gpu_cache_cap(work)), &
            &rec_insert_fold_bytes(setup%boxpd), self%traffic)
        call self%insert%open(setup, status, message)
        if( status /= 0 )then
            message = 'the insertion''s device refused an accumulation: '//message
            THROW_HARD(message)
        endif
        allocate(ipose(npose), iplane(npose), batch_of(n), where_miss(n), source=0)
        do i = 1, n
            batch_of(i) = self%kept_batch(pinds(i))
        enddo
        ! the kept batches
        do ib = 1, self%nkept
            np = 0
            do p = 1, npose
                if( batch_of(pose_ptcl(p)) /= ib ) cycle
                np         = np + 1
                ipose(np)  = p
                iplane(np) = self%kept_slot(pinds(pose_ptcl(p)))
            enddo
            if( np < 1 ) cycle
            call recop%insert_poses(ipose(1:np), iplane(1:np), ps, rots)
            call self%insert%add_held(self%kept(ib)%obs, self%box_crop, np, ps, rots, status, message)
            if( status /= 0 ) exit
        enddo
        ! the others, a batch of images at a time
        nmiss = count(batch_of == 0)
        if( status == 0 .and. nmiss > 0 )then
            miss = pack([(i, i=1,n)], batch_of == 0)
            allocate(powers(self%nk,MAXIMGBATCHSZ))
            do i0 = 1, nmiss, MAXIMGBATCHSZ
                i1 = min(nmiss, i0 + MAXIMGBATCHSZ - 1)
                nb = i1 - i0 + 1
                if( take_records(pinds(miss(i0:i1)), .true.) )then
                    call self%prepare_from(params, build, nb, pinds(miss(i0:i1)), .false., .true., pft_unused, ctf_unused, &
                        &obs, powers, status, message)
                else
                    call rsess%read(params, build, nb, pinds(miss(i0:i1)), [1,nb])
                    call self%prepare_from(params, build, nb, pinds(miss(i0:i1)), .false., .true., pft_unused, ctf_unused, &
                        &obs, powers, status, message, build%imgbatch(:nb))
                endif
                if( status /= 0 ) exit
                where_miss = 0
                do i = i0, i1
                    where_miss(miss(i)) = i - i0 + 1
                enddo
                np = 0
                do p = 1, npose
                    if( where_miss(pose_ptcl(p)) == 0 ) cycle
                    np         = np + 1
                    ipose(np)  = p
                    iplane(np) = where_miss(pose_ptcl(p))
                enddo
                if( np > 0 )then
                    call recop%insert_poses(ipose(1:np), iplane(1:np), ps, rots)
                    call self%insert%add_held(obs, self%box_crop, np, ps, rots, status, message)
                endif
                call obs%kill
                call pft_unused%kill
                call ctf_unused%kill
                deallocate(obs, pft_unused, ctf_unused)
                if( status /= 0 ) exit
            enddo
        endif
        if( status == 0 )then
            boxpd = setup%boxpd
            allocate(half(3,boxpd/2+1,boxpd,boxpd))
            call self%insert%fetch(half, status, message)
        endif
        if( status /= 0 )then
            message = 'the insertion''s device refused: '//message
            THROW_HARD(message)
        endif
        call recop%add_device_accum(half)
    end subroutine insert_half

    ! a 2D pass's class sums opened on their device with the pass's numbers; status 0, or message says why not
    subroutine open_sums( self, setup, status, message )
        class(gpu_ptcl_flow),          intent(inout) :: self
        type(cavg_sum_setup),          intent(in)    :: setup
        integer,                       intent(out)   :: status
        character(len=:), allocatable, intent(out)   :: message
        status  = 1
        message = 'the flow holds no class sums'' device'
        if( .not. allocated(self%sums) ) return
        call self%sums%open(setup, status, message)
        ! the sums stay on the device for the pass: the cache takes what the share leaves beside them
        if( status == 0 ) call self%session%set_cache_limit(self%budget%cache_bytes(), &
            &cavg_sum_grid_bytes(setup%ncls, setup%box), self%traffic)
    end subroutine open_sums

    ! The poses ps of the batch in hand's nplanes observations, with the planes' numbers pl, into the open class sums.
    ! A refusal stops
    subroutine add_sums( self, nplanes, pl, np, ps )
        class(gpu_ptcl_flow), intent(inout) :: self
        integer,              intent(in)    :: nplanes, np
        real,                 intent(in)    :: pl(:,:), ps(:,:)
        character(len=:), allocatable :: message
        integer :: status
        if( np < 1 ) return
        if( .not. allocated(self%sums) .or. .not. allocated(self%obs) .or. nplanes /= self%nheld )then
            THROW_HARD('the batch in hand has no observations for these poses; gpu_ptcl_flow%add_sums')
        endif
        call self%sums%add_held(self%obs, self%box_crop, nplanes, pl, np, ps, status, message)
        if( status /= 0 )then
            message = 'the class sums'' device refused a batch: '//message
            THROW_HARD(message)
        endif
    end subroutine add_sums

    ! the pass's class sums (3, box/2+1, box, 2, classes) back on the host; the device's sums are closed. A refusal stops
    subroutine fetch_sums( self, sums )
        class(gpu_ptcl_flow), intent(inout) :: self
        real,                 intent(out)   :: sums(:,:,:,:,:)
        character(len=:), allocatable :: message
        integer :: status
        if( .not. allocated(self%sums) ) THROW_HARD('the flow holds no class sums'' device; gpu_ptcl_flow%fetch_sums')
        call self%sums%fetch(sums, status, message)
        if( status /= 0 )then
            message = 'the class sums'' device refused the fetch: '//message
            THROW_HARD(message)
        endif
    end subroutine fetch_sums

    ! one line for the log: what the class sums' device holds
    function sums_line( self ) result( line )
        class(gpu_ptcl_flow), intent(in) :: self
        character(len=:), allocatable :: line
        line = 'no class sums'' device'
        if( allocated(self%sums) ) line = self%sums%describe()
    end function sums_line

    ! the kept observations released: the pass's insertion is done, or another pass begins
    subroutine drop_obs( self )
        class(gpu_ptcl_flow), intent(inout) :: self
        integer :: i
        if( allocated(self%kept) )then
            do i = 1, self%nkept
                if( allocated(self%kept(i)%obs) ) call self%kept(i)%obs%kill
            enddo
            deallocate(self%kept)
        endif
        if( associated(self%budget) .and. self%kept_bytes > 0_int64 ) call self%budget%hold_resident(-self%kept_bytes)
        self%kept_bytes = 0_int64
        self%nkept      = 0
        self%nrefused   = 0
        if( allocated(self%kept_batch) ) self%kept_batch = 0
        if( allocated(self%kept_slot)  ) self%kept_slot  = 0
    end subroutine drop_obs

    ! the batches whose observations are kept, and those that found no room
    subroutine kept_count( self, nkept, nrefused, nbytes )
        class(gpu_ptcl_flow), intent(in)  :: self
        integer,              intent(out) :: nkept, nrefused
        integer(int64),       intent(out) :: nbytes
        nkept    = self%nkept
        nrefused = self%nrefused
        nbytes   = self%kept_bytes
    end subroutine kept_count

    ! the lines of a reconstruction's bench record for a flow with a budget and traffic of its own: the route, what
    ! the memory rule reads, and what crossed
    subroutine write_bench( self, fnr, label )
        class(gpu_ptcl_flow), intent(in) :: self
        integer,              intent(in) :: fnr
        character(len=*),     intent(in) :: label
        if( .not. allocated(self%own_budget) .or. .not. allocated(self%own_traffic) ) return
        write(fnr,'(a,a)')  label//' compute route                 : ', 'GPU (the insertion and its observations)'
        write(fnr,'(a,a)')  label//' GPU budget                    : ', self%own_budget%describe()
        write(fnr,'(a,i0)') label//' GPU work share (bytes)        : ', self%own_budget%work_bytes()
        write(fnr,'(a,i0)') label//' GPU resident (bytes)          : ', self%own_budget%resident_bytes()
        call self%own_traffic%write_bench(fnr, label)
    end subroutine write_bench

    subroutine kill( self )
        class(gpu_ptcl_flow), intent(inout) :: self
        call self%drop_obs
        if( allocated(self%kept_batch) ) deallocate(self%kept_batch, self%kept_slot)
        if( allocated(self%pft) )then
            call self%pft%kill
            deallocate(self%pft)
        endif
        if( allocated(self%ctf) )then
            call self%ctf%kill
            deallocate(self%ctf)
        endif
        if( allocated(self%prep) )then
            call self%prep%kill
            deallocate(self%prep)
        endif
        if( allocated(self%insert) )then
            call self%insert%kill
            deallocate(self%insert)
        endif
        if( allocated(self%sums) )then
            call self%sums%kill
            deallocate(self%sums)
        endif
        if( allocated(self%obs) )then
            call self%obs%kill
            deallocate(self%obs)
        endif
        self%session => null()
        self%budget  => null()
        self%traffic => null()
        ! the session last: the devices are gone and their work completed at its kill
        if( allocated(self%own_session) )then
            call self%own_session%kill
            deallocate(self%own_session)
        endif
        if( allocated(self%own_budget) )then
            call self%own_budget%kill
            deallocate(self%own_budget)
        endif
        if( allocated(self%own_traffic) )then
            call self%own_traffic%kill
            deallocate(self%own_traffic)
        endif
        self%nheld   = 0
        self%exists  = .false.
        self%loaded  = .false.
        self%l_keep  = .false.
        self%l_sums  = .false.
    end subroutine kill

end module simple_matcher_gpu_ptcls
