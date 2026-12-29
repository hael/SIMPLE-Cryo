!@descr: a matcher pass's use of the GPU: its route, its budget, its traffic, and which of its steps run on the card
! One object a pass. It looks at the node when the key asks for the GPU, takes this part's share of the device,
! makes the devices of the steps that have a GPU form and hands each to the calculator that owns the step. The
! route, the budget and the traffic outlive those calculators; the pass's record is written from them.
module simple_matcher_gpu_pass
use, intrinsic :: iso_fortran_env,   only: int64, real64
use omp_lib,                         only: omp_get_wtime
use simple_defs,                     only: logfhandle, dp
use simple_defs_pftc,                only: PFTC_SC_TEMP, PFTC_MAP_WINDOW, PFTC_MAP_DISK, PFTC_MAP_CENTRED, PFTC_MAP_CENTRING, PFTC_TILE_MAP,&
    &PFTC_TILE_CENTRING, PFTC_PAIR_LOSS, PFTC_PAIR_ROT, PFTC_PAIR_X, PFTC_PAIR_Y, PFTC_PAIR_REF, PFTC_PAIR_WIDTH
use simple_error,                    only: simple_exception
use simple_allocation_record,        only: allocation_record
use simple_builder,                  only: builder
use simple_cavg_sum_device,          only: cavg_sum_setup, cavg_sum_batch_room
use simple_compute_route,            only: compute_route
use simple_eul_prob_fill_flow,       only: eul_prob_fill_flow, flow_batch
use simple_eul_prob_tab,             only: eul_prob_tab, eul_prob_fill_base
use simple_eul_prob_tab_neigh,       only: eul_prob_tab_neigh
use simple_eul_prob_tab2D,           only: eul_prob_tab2D
use simple_eul_prob_tab_utils,       only: disk_radius_px, map_prior_weight, shift_needs_disk
use simple_gpu_array_device,         only: gpu_array
use simple_gpu_budget,               only: gpu_budget, gpu_share_count
use simple_gpu_device,               only: gpu_session
use simple_gpu_open,                 only: open_gpu_route
use simple_gpu_traffic,              only: gpu_traffic
use simple_matcher_gpu_ptcls,        only: gpu_ptcl_flow
use simple_matcher_memory,           only: matcher_card_batch, matcher_cut_batch
use simple_oris,                     only: oris
use simple_parameters,               only: parameters
use simple_pftc_device,              only: pftc_match_device, pftc_shift_lattice
use simple_pftc_device_factory,      only: make_pftc_match_device
use simple_pftc_view_device,         only: pftc_view_device
use simple_pftc_view_device_factory, only: make_pftc_view_device
use simple_polarft_calc,             only: polarft_calc
use simple_strategy2D_alloc,         only: s2D, is_fresh_2D_start, keyed_populated_class
use simple_strategy3D_alloc,         only: s3D
use simple_type_defs,                only: OBJFUN_EUCLID
implicit none

public :: matcher_gpu_pass, poses2D_form
private
#include "simple_local_flags.inc"

! the inverse temperature at which a row's draw is its least loss, and the variate that takes the first rotation of
! it: any difference of two losses that a float32 holds leaves the larger without weight, and the smallest variate
! above zero stops at the first rotation that has any
real, parameter :: ROWS_ARGMIN_TEMP = 1.e15, ROWS_ARGMIN_VARIATE = tiny(1.)

! A batch of a classic search on the matching device: every reference's least loss over the rotations and the
! first rotation that has it, and in a search with shifts the refined pairs of the best references
type, extends(flow_batch) :: rows_batch
  contains
    procedure :: gather => rows_gather
end type rows_batch

type :: matcher_gpu_pass
    type(compute_route)               :: route                 ! CPU or GPU for the pass's steps that have both
    type(gpu_budget)                  :: budget                ! this part's share of the GPU (GPU route)
    type(gpu_traffic)                 :: traffic               ! what crossed to the GPU and back in this pass
    character(len=:),     allocatable :: kernel_cache          ! the look's line for the kernels' cache
    type(gpu_session)                 :: session               ! the pass's hold on the GPU, from its first device to its release
    integer(int64)                    :: resident = 0_int64    ! the most the devices held resident at once in the pass
    logical                           :: l_match  = .false.    ! the table's match runs on the card
    logical                           :: l_view   = .false.    ! the continuous view solves' cost runs on the card
    class(gpu_ptcl_flow), allocatable :: ptcls                 ! allocated: the pass's particles are prepared and inserted on the card
    integer(int64)                    :: kept_bytes = 0_int64  ! the observations the pass kept on the card at its insertion
    integer                           :: kept_batches = 0, kept_refused = 0 ! the batches that kept theirs, and those without room
    logical                           :: l_particles = .false. ! the pass's particles were prepared and inserted on the card
    ! the classic climb's reference scores from the card: the calculator's references of the states that exist, the
    ! pairs scored and the seconds that took, the host's part included
    logical                           :: l_rows      = .false.
    logical                           :: l_poses     = .false. ! the search is exhaustive with shifts: each particle's best pose comes back
    integer,              allocatable :: row_irefs(:)
    integer                           :: pose_ncap   = 0       ! a search of poses: the refined pairs a particle
    integer(int64)                    :: rows_scored = 0_int64
    real(real64)                      :: rows_secs   = 0._real64
  contains
    procedure :: open
    procedure :: cut_batch
    procedure :: new
    procedure :: load_match
    procedure :: load_match2D
    procedure, private :: match_loaded
    procedure, private :: match_refused
    procedure :: load_rows
    procedure :: score_rows
    procedure :: load_rows2D
    procedure :: load_poses2D
    procedure :: score_poses2D
    procedure :: score_rows2D
    procedure :: open_class_sums
    procedure :: score_inpl_rows2D
    procedure :: score_start_poses2D
    procedure, private :: keep_poses
    procedure :: load_particles
    procedure :: drop_particles
    procedure :: note_resident
    procedure :: on_gpu
    procedure :: release
    procedure :: kill
end type matcher_gpu_pass

contains

    ! Whether iteration which_iter of a 2D pass is an exhaustive search with shifts under the polar shift map, which the
    ! card searches whole: the terminal pass of solve2D. The first two iterations search no shift (prep_strategy2D_batch),
    ! and the stream's pool keeps the host's routes
    pure logical function poses2D_form( params, which_iter )
        class(parameters), intent(in) :: params
        integer,           intent(in) :: which_iter
        poses2D_form = trim(params%refine) == 'greedy' .and. params%l_centring .and. params%l_doshift .and.&
            &params%cc_objfun == OBJFUN_EUCLID .and. trim(params%stream2d) /= 'yes' .and. which_iter > 2
    end function poses2D_form

    ! The pass's route and, on the GPU route, this part's share of the device, before the batches are cut to it: l_form,
    ! the pass has a step with a GPU form. The route is the mlx key's; a planned part (alloc) shares the device with
    ! the lanes admitted, any other with the parts that run at once
    subroutine open( self, params, l_form, alloc )
        class(matcher_gpu_pass),            intent(inout) :: self
        class(parameters),                  intent(in)    :: params
        logical,                            intent(in)    :: l_form
        class(allocation_record), optional, intent(in)    :: alloc
        integer(int64) :: cache_cap, share
        integer        :: nshare
        call self%kill
        call self%traffic%new
        self%rows_scored = 0_int64
        self%rows_secs   = 0._real64
        if( .not. l_form )then
            call open_gpu_route(params%mlx, .true., 1, self%route, self%budget, self%traffic, no_form='this pass')
            return
        endif
        nshare    = gpu_share_count(params%nparts, params%ncunits)
        cache_cap = -1_int64
        share     = 0_int64
        if( present(alloc) )then
            nshare    = gpu_share_count(params%nparts, alloc%gpu_lanes())
            cache_cap = alloc%cache_bytes()
            share     = alloc%device_bytes()
        endif
        ! the match and the view cost on the device are custom kernels
        call open_gpu_route(params%mlx, .true., nshare, self%route, self%budget, self%traffic, cache_cap=cache_cap,&
            &kernel_cache=self%kernel_cache, share_bytes=share)
    end subroutine open

    ! The batch of an opened pass that holds its particles on the card, cut to what the devices' loads take in the work
    ! share, before anything is made for a batch: the match of nspace directions (2D: classes) by nstates states, with
    ! l_lattices on its shift lattices, and with box_sums the class sums of that box. The log says so where it is cut
    subroutine cut_batch( self, params, nspace, nstates, l_lattices, batchsz, box_sums )
        class(matcher_gpu_pass), intent(in)    :: self
        class(parameters),       intent(in)    :: params
        integer,                 intent(in)    :: nspace, nstates
        logical,                 intent(in)    :: l_lattices
        integer,                 intent(inout) :: batchsz
        integer, optional,       intent(in)    :: box_sums
        integer :: room, cut
        if( .not. self%route%on_gpu() ) return
        room = matcher_card_batch(params, nspace, nstates, l_lattices, self%budget%work_bytes())
        if( present(box_sums) ) room = min(room, cavg_sum_batch_room(nspace, box_sums, self%budget%work_bytes()))
        cut = matcher_cut_batch(batchsz, params%nthr, room)
        if( cut < batchsz ) write(logfhandle,'(A,I0,A,I0,A)') '>>> GPU BUDGET       alignment batch reduced from ', batchsz, &
            &' to ', cut, ' particles: the work share holds no more beside the pass''s work'
        batchsz = cut
    end subroutine cut_batch

    ! On the opened pass's GPU route, the devices of its steps: l_match the dense table's match (the
    ! polar calculator adopts the matching device), l_view the view solves' cost (the view calculator adopts its
    ! device and loads its references), l_rows the classic search's scores (the matching device, as load_rows loads
    ! it), l_poses with l_rows: an exhaustive search with shifts, of which each particle's best pose comes back. After
    ! the calculators are made, before the references are memoised. With host_ptcls the caller prepares its particles
    ! on the host and reads them there: none is held on the card
    subroutine new( self, params, build, l_match, l_view, l_rows, l_poses, host_ptcls )
        class(matcher_gpu_pass), target,   intent(inout) :: self
        class(parameters),                 intent(in)    :: params
        class(builder),                    intent(inout) :: build
        logical,                           intent(in)    :: l_match, l_view, l_rows, l_poses
        logical,                 optional, intent(in)    :: host_ptcls
        class(pftc_match_device), allocatable :: match_device
        class(pftc_view_device),  allocatable :: view_device
        character(len=:),         allocatable :: message
        integer :: status
        logical :: l_hold
        if( .not. (l_match .or. l_view .or. l_rows) ) return
        l_hold = .true.
        if( present(host_ptcls) ) l_hold = .not. host_ptcls
        if( self%route%on_gpu() )then
            ! the session is opened before the first device and closed by release, after the pass's last use of the card
            call self%session%new(status, message)
            if( status == 0 .and. l_view )then
                call make_pftc_view_device(self%session, self%budget, self%traffic, view_device, status, message)
                if( status == 0 ) call build%pcont%adopt_device(view_device, self%route%required(), status, message)
                self%l_view = status == 0
            endif
            if( (l_match .or. l_rows) .and. status == 0 )then
                call make_pftc_match_device(self%session, self%budget, self%traffic, match_device, status, message)
                if( status == 0 ) call build%pftc%adopt_matcher(match_device)
                self%l_match = l_match .and. status == 0
                self%l_rows  = l_rows .and. status == 0
                self%l_poses = l_poses .and. self%l_rows
            endif
            if( status /= 0 )then
                call self%route%fall_back(message)
                self%l_match = .false.
                self%l_view  = .false.
                self%l_rows  = .false.
                self%l_poses = .false.
            endif
            ! the particles go where the table is matched: nothing of them comes back to a host table. A classic search
            ! reads the rows or the poses alone, but a climb with shifts searches those on the host's transforms
            if( l_hold .and. (self%l_match .or. self%l_poses .or. (self%l_rows .and. .not. params%l_doshift)) ) &
                &call self%load_particles(params, build)
        endif
        if( self%route%refused() ) THROW_HARD(self%route%why())
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
        if( self%route%on_gpu() )then
            write(logfhandle,'(A)') '>>> GPU BUDGET       '//self%budget%describe()
            if( len(self%kernel_cache) > 0 ) write(logfhandle,'(A)') '>>> GPU KERNEL CACHE '//self%kernel_cache
        endif
    end subroutine new

    ! The pass's particles on the card where its scores are made there: the preparation's and the insertion's
    ! devices made and loaded with the calculator's rings and the builder's masks. A refusal leaves the host's
    ! preparation and insertion, with its reason in the log, or stops where the key requires the GPU
    subroutine load_particles( self, params, build )
        class(matcher_gpu_pass), target, intent(inout) :: self
        class(parameters),               intent(in)    :: params
        class(builder),                  intent(inout) :: build
        character(len=:), allocatable :: message
        real,             allocatable :: rings(:,:,:)
        integer :: status, pdim(3), k, p
        logical :: l_2D
        l_2D = trim(params%oritype) == 'ptcl2D'
        if( params%l_cart_refine ) return
        if( trim(params%oritype) /= 'ptcl3D' .and. .not. l_2D ) return
        allocate(gpu_ptcl_flow :: self%ptcls)
        if( l_2D )then
            ! a 2D pass sums its classes where the 3D pass inserts
            call self%ptcls%new(self%session, self%budget, self%traffic, status, message, l_class_sums=.true.)
        else
            call self%ptcls%new(self%session, self%budget, self%traffic, status, message)
        endif
        if( status == 0 )then
            pdim = build%pftc%get_pdim_interp()
            allocate(rings(2,pdim(1),pdim(3)-pdim(2)+1))
            do k = pdim(2), pdim(3)
                do p = 1, pdim(1)
                    rings(:,p,k-pdim(2)+1) = build%pftc%get_coord(p, k)
                enddo
            enddo
            call self%ptcls%load(params, build, pdim(2), rings, status, message)
        endif
        self%l_particles = status == 0
        ! the calculator is made for the pass's largest batch: the matching device leaves it room
        if( self%l_particles ) call build%pftc%expect_held(build%pftc%get_nptcls(), &
            &self%ptcls%held_bytes(build%pftc%get_nptcls()))
        if( status /= 0 )then
            call self%ptcls%kill
            deallocate(self%ptcls)
            if( self%route%required() ) THROW_HARD('the particles'' devices refused the pass: '//message)
            write(logfhandle,'(A)') '>>> PARTICLES ON THE HOST: '//message
        endif
    end subroutine load_particles

    ! the particles' devices released with what they kept: the pass's insertion is done
    subroutine drop_particles( self )
        class(matcher_gpu_pass), intent(inout) :: self
        if( .not. allocated(self%ptcls) ) return
        call self%ptcls%kept_count(self%kept_batches, self%kept_refused, self%kept_bytes)
        ! what stayed on the device beside the references counts as resident in the record
        self%resident = max(self%resident, self%budget%resident_top_bytes())
        call self%ptcls%kill
        deallocate(self%ptcls)
    end subroutine drop_particles

    ! The table's pass loaded on the matching device, once the iteration's model is set: the dense table's fill
    ! made the device's, the neighbourhood table told to fill there. A refused load stops where the key requires
    ! the GPU; otherwise the calculator drops its device and the table keeps the host's fill
    subroutine load_match( self, build, tab )
        class(matcher_gpu_pass), intent(inout) :: self
        class(builder),          intent(inout) :: build
        class(eul_prob_tab),     intent(inout) :: tab
        class(eul_prob_fill_base), allocatable :: fill
        character(len=:),          allocatable :: message, route
        integer :: status
        if( .not. self%l_match ) return
        select type( tab )
            class is( eul_prob_tab_neigh )
                call tab%load_match(status, message)
                route = 'the neighbourhood table on the matching device'
            class default
                allocate(eul_prob_fill_flow :: fill)
                select type( fill )
                    type is( eul_prob_fill_flow )
                        call fill%load(tab, status, message)
                end select
                if( status == 0 )then
                    route = fill%route_name()
                    call tab%set_fill(fill)
                else
                    deallocate(fill)
                endif
        end select
        if( status == 0 )then
            call self%match_loaded(build, route)
        else
            call self%match_refused(build, message)
        endif
    end subroutine load_match

    ! The 2D table's pass loaded on the matching device, once the iteration's model is set: its classes as the
    ! directions of one state, and the table told to fill there. A refused load stops where the key requires the
    ! GPU; otherwise the calculator drops its device and the table keeps the host's fill
    subroutine load_match2D( self, build, tab )
        class(matcher_gpu_pass), intent(inout) :: self
        class(builder),          intent(inout) :: build
        class(eul_prob_tab2D),   intent(inout) :: tab
        character(len=:), allocatable :: message
        integer :: status
        if( .not. self%l_match ) return
        call tab%load_match(status, message)
        if( status == 0 )then
            call self%match_loaded(build, 'the 2D table on the matching device (rows, pools, screens and fits on the GPU)')
        else
            call self%match_refused(build, message)
            ! a table the host fills takes the host's particles and sums
            call self%drop_particles
        endif
    end subroutine load_match2D

    ! A 2D pass's class sums opened on the particles' flow, once the class averager has its numbers (setup). A pass
    ! whose particles are not on the GPU, or whose sums are refused, runs whole on the host: a stop where the key
    ! requires the GPU, otherwise the devices are dropped and the log says why
    subroutine open_class_sums( self, build, setup )
        class(matcher_gpu_pass), intent(inout) :: self
        class(builder),          intent(inout) :: build
        type(cavg_sum_setup),    intent(in)    :: setup
        character(len=:), allocatable :: message
        integer :: status
        if( .not. (self%l_match .or. self%l_rows) ) return
        if( allocated(self%ptcls) )then
            call self%ptcls%open_sums(setup, status, message)
            if( status == 0 )then
                write(logfhandle,'(A)') '>>> GPU DEVICE       '//self%ptcls%sums_line()
                call self%note_resident
                return
            endif
            message = 'the class sums'' device refused the pass: '//message
        else
            message = 'the particles are not on the GPU, so the pass is the host''s'
        endif
        if( self%route%required() ) THROW_HARD(message)
        call self%drop_particles
        call build%pftc%drop_matcher
        self%l_match = .false.
        self%l_rows  = .false.
        self%l_poses = .false.
        call self%route%fall_back(message)
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
    end subroutine open_class_sums

    ! The in-plane rows of a matched 2D batch whose particles are held on the GPU, after its assignment: for each
    ! of the batch's particles pinds (the table's i_first on) with a committed class, that class's losses over the
    ! rotations at the committed shift, into the search's state; for one the table gave no populated class, the
    ! score of the pose its search starts from, which it falls back to. From the primary thread
    subroutine score_inpl_rows2D( self, params, build, tab, pinds, i_first )
        class(matcher_gpu_pass), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        class(builder),          intent(inout) :: build
        class(eul_prob_tab2D),   intent(in)    :: tab
        integer,                 intent(in)    :: pinds(:), i_first
        class(gpu_array), pointer     :: hpft, hctf
        integer,          allocatable :: slots(:), iptcls(:), irefs(:)
        real,             allocatable :: shifts(:,:), rows(:,:)
        logical,          allocatable :: l_start(:)
        integer :: np, ib, n, nheld, nkh, icls, nrots, j
        if( .not. self%l_match .or. .not. allocated(self%ptcls) ) return
        associate( pftc => build%pftc )
        np    = size(pinds)
        nrots = pftc%get_nrots()
        if( allocated(s2D%inpl_rows) )then
            if( size(s2D%inpl_rows,1) /= nrots .or. size(s2D%inpl_rows,2) < np ) deallocate(s2D%inpl_rows, s2D%inpl_rows_ok)
        endif
        if( .not. allocated(s2D%inpl_rows) ) allocate(s2D%inpl_rows(nrots,np), s2D%inpl_rows_ok(np))
        s2D%inpl_rows_ok = .false.
        call self%ptcls%batch_in_hand(hpft, hctf, nheld, nkh)
        if( nheld /= np ) THROW_HARD('the GPU holds another batch; score_inpl_rows2D')
        allocate(slots(np), iptcls(np), irefs(np), shifts(2,np))
        n = 0
        do ib = 1, np
            icls = tab%assgn_map(i_first+ib-1)%icls
            if( icls < 1 ) cycle
            if( .not. pftc%match_has_ref(icls) ) cycle
            n           = n + 1
            slots(n)    = ib
            iptcls(n)   = pinds(ib)
            irefs(n)    = icls
            shifts(:,n) = 0.
            if( params%l_doshift .and. tab%assgn_map(i_first+ib-1)%has_sh )then
                shifts(:,n) = [tab%assgn_map(i_first+ib-1)%x, tab%assgn_map(i_first+ib-1)%y]
            endif
        enddo
        if( n > 0 )then
            allocate(rows(nrots,n))
            call pftc%match_inplane_rows(hpft, hctf, nkh, n, slots(1:n), iptcls(1:n), irefs(1:n), shifts(:,1:n), rows)
            do j = 1, n
                s2D%inpl_rows(:,slots(j))  = rows(:,j)
                s2D%inpl_rows_ok(slots(j)) = .true.
            enddo
            deallocate(rows)
        endif
        ! the particles the table gave no populated class
        allocate(l_start(np))
        do ib = 1, np
            icls        = tab%assgn_map(i_first+ib-1)%icls
            l_start(ib) = icls < 1
            if( .not. l_start(ib) ) l_start(ib) = s2D%cls_pops(icls) <= 0
        enddo
        end associate
        call self%score_start_poses2D(params, build, pinds, l_start)
    end subroutine score_inpl_rows2D

    ! The scores of a batch's held particles pinds at the poses their searches start from, of every particle or of
    ! those of l_which: the stored class and rotation, or, where the class is none or emptied, the populated class
    ! the probabilistic routes pick by key; the classic routes' pick is their stream's and is not scored here.
    ! Each class's unshifted losses over the rotations from the device, the score at the rotation into the search's
    ! state. From the primary thread
    subroutine score_start_poses2D( self, params, build, pinds, l_which )
        class(matcher_gpu_pass), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        class(builder),          intent(inout) :: build
        integer,                 intent(in)    :: pinds(:)
        logical, optional,       intent(in)    :: l_which(:)
        class(gpu_array), pointer     :: hpft, hctf
        integer,          allocatable :: slots(:), iptcls(:), irefs(:), irots(:)
        real,             allocatable :: shifts(:,:), rows(:,:)
        integer :: np, ib, n, nheld, nkh, icls, irot, nrots, j
        logical :: l_pick
        if( .not. (self%l_match .or. self%l_rows) .or. .not. allocated(self%ptcls) ) return
        associate( pftc => build%pftc, os => build%spproj_field )
        np    = size(pinds)
        nrots = pftc%get_nrots()
        if( allocated(s2D%prev_corrs) )then
            if( size(s2D%prev_corrs) < np ) deallocate(s2D%prev_corrs, s2D%prev_classes)
        endif
        if( .not. allocated(s2D%prev_corrs) ) allocate(s2D%prev_corrs(np), s2D%prev_classes(np))
        s2D%prev_corrs   = -1.
        s2D%prev_classes = 0
        call self%ptcls%batch_in_hand(hpft, hctf, nheld, nkh)
        if( nheld /= np ) THROW_HARD('the GPU holds another batch; score_start_poses2D')
        allocate(slots(np), iptcls(np), irefs(np), irots(np))
        n = 0
        do ib = 1, np
            if( present(l_which) )then
                if( .not. l_which(ib) ) cycle
            endif
            if( os%get_state(pinds(ib)) < 1 ) cycle
            icls = 0
            irot = 1
            if( .not. is_fresh_2D_start(params, params%which_iter, os%isthere(pinds(ib), 'class')) )then
                icls = nint(os%get(pinds(ib), 'class'))
                irot = pftc%get_roind(360. - os%e3get(pinds(ib)))
            endif
            if( icls > params%ncls .or. irot < 1 .or. irot > nrots ) cycle
            l_pick = icls < 1
            if( .not. l_pick ) l_pick = s2D%cls_pops(icls) <= 0
            if( l_pick )then
                if( .not. params%l_prob_align_mode ) cycle
                icls = keyed_populated_class(params%which_iter, pinds(ib), params%ncls)
            endif
            if( .not. pftc%match_has_ref(icls) ) cycle
            n         = n + 1
            slots(n)  = ib
            iptcls(n) = pinds(ib)
            irefs(n)  = icls
            irots(n)  = irot
        enddo
        if( n > 0 )then
            allocate(rows(nrots,n), shifts(2,n))
            shifts = 0.
            call pftc%match_inplane_rows(hpft, hctf, nkh, n, slots(1:n), iptcls(1:n), irefs(1:n), shifts, rows)
            do j = 1, n
                s2D%prev_corrs(slots(j))   = exp(-max(0., rows(irots(j),j)))
                s2D%prev_classes(slots(j)) = irefs(j)
            enddo
        endif
        end associate
    end subroutine score_start_poses2D

    ! a table's pass is on the matching device: said in the log, its resident bytes noted
    subroutine match_loaded( self, build, route )
        class(matcher_gpu_pass), intent(inout) :: self
        class(builder),          intent(in)    :: build
        character(len=*),        intent(in)    :: route
        write(logfhandle,'(A)') '>>> GPU DEVICE       '//build%pftc%describe_matcher()
        write(logfhandle,'(A)') '>>> FILL ROUTE       '//route
        call self%note_resident
    end subroutine match_loaded

    ! the matching device refused a table's pass (why): a stop where the key requires the GPU; otherwise the
    ! calculator drops its device and the pass's route is the host's, said in the log
    subroutine match_refused( self, build, why )
        class(matcher_gpu_pass), intent(inout) :: self
        class(builder),          intent(inout) :: build
        character(len=*),        intent(in)    :: why
        character(len=:), allocatable :: message
        message = 'the matching device refused the pass: '//why
        if( self%route%required() ) THROW_HARD(message)
        call build%pftc%drop_matcher
        self%l_match = .false.
        if( .not. self%l_view ) call self%route%fall_back(message)
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
    end subroutine match_refused

    ! A classic search's references loaded on the calculator's matching device, once they are memoised and the search
    ! knows which states exist: those states' references, as a pass of rows alone or, for the poses, with the lattices
    ! of shifts and the refined pairs a state, and room in the search's state for a batch of nbatch particles. A refusal
    ! stops where the key requires the GPU; otherwise the host scores
    subroutine load_rows( self, params, pftc, nbatch )
        class(matcher_gpu_pass), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        class(polarft_calc),     intent(inout) :: pftc
        integer,                 intent(in)    :: nbatch
        character(len=:), allocatable :: message
        integer :: status, istate, iproj, n, nactive, nper
        if( .not. self%l_rows ) return
        if( allocated(self%row_irefs) ) deallocate(self%row_irefs)
        if( allocated(s3D%row_corrs)  ) deallocate(s3D%row_corrs, s3D%row_inpls)
        if( allocated(s3D%pose_refs)  ) deallocate(s3D%pose_refs, s3D%pose_inpls, s3D%pose_corrs, s3D%pose_shs)
        nactive = count(s3D%state_exists)
        allocate(self%row_irefs(nactive*params%nspace))
        n = 0
        do istate = 1, params%nstates
            if( .not. s3D%state_exists(istate) ) cycle
            do iproj = 1, params%nspace
                n                 = n + 1
                self%row_irefs(n) = (istate - 1) * params%nspace + iproj
            enddo
        enddo
        if( self%l_poses )then
            nper = min(params%nspace, max(1, params%npeaks_inpl))
            self%pose_ncap = nper * nactive
            call pftc%load_matcher(n, self%row_irefs, params%nspace, nactive, nper, nper * nactive, params%shift_sigma / params%smpd,&
                &disk_radius_px(params%shift_sigma, params%smpd, params%box), status, message)
        else
            call pftc%load_matcher(n, self%row_irefs, params%nspace, nactive, 0, 0, 0., 0., status, message)
        endif
        if( status == 0 )then
            write(logfhandle,'(A)') '>>> GPU DEVICE       '//pftc%describe_matcher()
            if( self%l_poses )then
                allocate(s3D%pose_refs(nbatch), s3D%pose_inpls(nbatch), source=0)
                allocate(s3D%pose_corrs(nbatch), s3D%pose_shs(2,nbatch), source=0.)
                write(logfhandle,'(A)') '>>> SEARCH POSES     every reference, rotation and shift of a batch on the GPU'
            else
                allocate(s3D%row_corrs(params%nspace*params%nstates,nbatch), source=0.)
                allocate(s3D%row_inpls(params%nspace*params%nstates,nbatch), source=0)
                write(logfhandle,'(A)') '>>> SEARCH SCORES    every reference of a batch on the GPU, the climb on the host'
            endif
            call self%note_resident
            return
        endif
        message = 'the matching device refused the search''s references: '//message
        if( self%route%required() ) THROW_HARD(message)
        call pftc%drop_matcher
        self%l_rows  = .false.
        self%l_poses = .false.
        deallocate(self%row_irefs)
        ! a search that scores on the host reads the particles there
        call self%drop_particles
        self%l_particles = .false.
        if( .not. self%l_view ) call self%route%fall_back(message)
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
    end subroutine load_rows

    ! The rows of a batch of a classic search from the card, before the batch's search loop: particles pinds of the
    ! orientations os, the first of them at place first of the pass's sample. A row is a score as the host gives it,
    ! exp(-loss); a search of poses keeps each particle's best instead. Called from the primary thread, outside every
    ! parallel region. A search of poses over a list a particle: norow (references, particles) names the pairs outside
    ! the lists, and widths takes each kept pose's shift width (negative where the stored shift is kept)
    subroutine score_rows( self, params, pftc, os, pinds, first, norow, widths )
        class(matcher_gpu_pass),       intent(inout) :: self
        class(parameters),             intent(in)    :: params
        class(polarft_calc), target,   intent(inout) :: pftc
        class(oris),                   intent(in)    :: os
        integer,                       intent(in)    :: pinds(:), first
        logical,             optional, intent(in)    :: norow(:,:)
        real,                optional, intent(out)   :: widths(:)
        class(rows_batch), allocatable :: batch
        type(pftc_shift_lattice) :: centring
        integer,  allocatable :: kinds(:)
        real(dp), allocatable :: priors(:)
        real(real64) :: t0
        real         :: shsig
        integer      :: np, j, r, i, nroom, ncap
        if( .not. self%l_rows ) return
        t0        = omp_get_wtime()
        s3D%row_n = 0
        np        = size(pinds)
        if( self%l_poses )then
            nroom = size(s3D%pose_refs)
        else
            nroom = size(s3D%row_corrs,2)
        endif
        if( np > nroom ) THROW_HARD('a batch larger than the rows'' room; score_rows')
        allocate(batch)
        batch%irefs = self%row_irefs
        if( present(norow) ) batch%norow = norow
        allocate(kinds(np), source=0)
        allocate(priors(np), source=0._dp)
        ncap = 0
        if( self%l_poses )then
            ncap     = self%pose_ncap
            centring = pftc%match_lattice(PFTC_MAP_CENTRING)
            ! a particle's lattice: the window, or the disk where its shift may lie outside; at its first centring
            ! under the disk's prior, about a centre the centring lattice finds first
            do i = 1, np
                shsig    = os%get(pinds(i), 'shsig')
                kinds(i) = PFTC_MAP_WINDOW
                if( .not. shift_needs_disk(shsig, params%trs) ) cycle
                kinds(i) = PFTC_MAP_DISK
                if( shsig >= 0. ) cycle
                priors(i) = map_prior_weight(params%shift_sigma, params%smpd)
                if( centring%nsh > 0 ) kinds(i) = PFTC_MAP_CENTRED
            enddo
        endif
        call batch%cut(pftc, pinds, kinds, priors, ncap)
        call pftc%match(batch%ntiles, batch%tiles(:,1:batch%ntiles), batch)
        if( self%l_poses )then
            call self%keep_poses(batch, widths)
        else
            ! the tiles hold the particles by half: order gives each its place in the batch
            !$omp parallel do default(shared) private(j,i,r) proc_bind(close) schedule(static)
            do j = 1, np
                i = batch%order(j)
                do r = 1, size(self%row_irefs)
                    s3D%row_corrs(self%row_irefs(r),i) = exp(-max(0., batch%lows(r,j)))
                    s3D%row_inpls(self%row_irefs(r),i) = batch%irots(r,j)
                enddo
            enddo
            !$omp end parallel do
        endif
        s3D%row_first    = first
        s3D%row_n        = np
        self%rows_scored = self%rows_scored + int(np, int64) * int(size(self%row_irefs), int64)
        self%rows_secs   = self%rows_secs + (omp_get_wtime() - t0)
        deallocate(batch, kinds, priors)
    end subroutine score_rows

    ! The classes of a classic 2D search without shifts loaded on the calculator's matching device as a pass of rows
    ! alone, once they are memoised, with room in the search's state for a batch of nbatch particles. A refusal stops
    ! where the key requires the GPU; otherwise the host scores
    subroutine load_rows2D( self, params, pftc, nbatch )
        class(matcher_gpu_pass), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        class(polarft_calc),     intent(inout) :: pftc
        integer,                 intent(in)    :: nbatch
        character(len=:), allocatable :: message
        integer :: status, icls
        if( .not. self%l_rows ) return
        if( allocated(self%row_irefs) ) deallocate(self%row_irefs)
        if( allocated(s2D%row_corrs)  ) deallocate(s2D%row_corrs, s2D%row_inpls)
        s2D%row_n = 0
        allocate(self%row_irefs(params%ncls))
        do icls = 1, params%ncls
            self%row_irefs(icls) = icls
        enddo
        call pftc%load_matcher(params%ncls, self%row_irefs, params%ncls, 1, 0, 0, 0., 0., status, message)
        if( status == 0 )then
            write(logfhandle,'(A)') '>>> GPU DEVICE       '//pftc%describe_matcher()
            write(logfhandle,'(A)') '>>> SEARCH SCORES    every class of a batch on the GPU, the class search on the host'
            allocate(s2D%row_corrs(params%ncls,nbatch), source=0.)
            allocate(s2D%row_inpls(params%ncls,nbatch), source=0)
            call self%note_resident
            return
        endif
        message = 'the matching device refused the search''s classes: '//message
        if( self%route%required() ) THROW_HARD(message)
        call pftc%drop_matcher
        call self%drop_particles
        self%l_rows = .false.
        deallocate(self%row_irefs)
        call self%route%fall_back(message)
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
    end subroutine load_rows2D

    ! The classes of a 2D search of poses loaded on the calculator's matching device, once they are memoised: every
    ! class as the directions of one state, with the lattices of shifts and the refined pairs a particle, and room in
    ! the search's state for a batch of nbatch particles; score_rows then keeps each particle's best pose. A refusal
    ! stops where the key requires the GPU; otherwise the host searches
    subroutine load_poses2D( self, params, pftc, nbatch )
        class(matcher_gpu_pass), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        class(polarft_calc),     intent(inout) :: pftc
        integer,                 intent(in)    :: nbatch
        character(len=:), allocatable :: message
        integer :: status, icls, nper
        if( .not. (self%l_rows .and. self%l_poses) ) return
        if( allocated(self%row_irefs) ) deallocate(self%row_irefs)
        if( allocated(s3D%pose_refs)  ) deallocate(s3D%pose_refs, s3D%pose_inpls, s3D%pose_corrs, s3D%pose_shs)
        allocate(self%row_irefs(params%ncls))
        do icls = 1, params%ncls
            self%row_irefs(icls) = icls
        enddo
        nper           = min(params%ncls, max(1, params%npeaks_inpl))
        self%pose_ncap = nper
        call pftc%load_matcher(params%ncls, self%row_irefs, params%ncls, 1, nper, nper, params%shift_sigma / params%smpd,&
            &disk_radius_px(params%shift_sigma, params%smpd, params%box), status, message)
        if( status == 0 )then
            write(logfhandle,'(A)') '>>> GPU DEVICE       '//pftc%describe_matcher()
            write(logfhandle,'(A)') '>>> SEARCH POSES     every class, rotation and shift of a batch on the GPU'
            allocate(s3D%pose_refs(nbatch), s3D%pose_inpls(nbatch), source=0)
            allocate(s3D%pose_corrs(nbatch), s3D%pose_shs(2,nbatch), source=0.)
            if( allocated(s2D%pose_widths) ) deallocate(s2D%pose_widths)
            allocate(s2D%pose_widths(nbatch), source=-1.)
            call self%note_resident
            return
        endif
        message = 'the matching device refused the search''s classes: '//message
        if( self%route%required() ) THROW_HARD(message)
        call pftc%drop_matcher
        call self%drop_particles
        self%l_rows  = .false.
        self%l_poses = .false.
        deallocate(self%row_irefs)
        call self%route%fall_back(message)
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
    end subroutine load_poses2D

    ! The poses of a batch of an exhaustive 2D search from the card, before the batch's search loop, as score_rows keeps
    ! them, each with its shift's width: over the populated classes, those the host's search scores
    subroutine score_poses2D( self, params, pftc, os, pinds, first )
        class(matcher_gpu_pass),     intent(inout) :: self
        class(parameters),           intent(in)    :: params
        class(polarft_calc), target, intent(inout) :: pftc
        class(oris),                 intent(in)    :: os
        integer,                     intent(in)    :: pinds(:), first
        logical, allocatable :: norow(:,:)
        if( .not. (self%l_rows .and. self%l_poses) ) return
        norow = spread(s2D%cls_pops <= 0, 2, size(pinds))
        call self%score_rows(params, pftc, os, pinds, first, norow, s2D%pose_widths(1:size(pinds)))
        deallocate(norow)
    end subroutine score_poses2D

    ! The rows of a batch of a classic 2D search from the card, before the batch's search loop: every class's best
    ! score over the rotations at the stored shift, exp(-loss) as the host gives a score, and the rotation that has
    ! it, for particles pinds in the batch's order. Called from the primary thread, outside every parallel region
    subroutine score_rows2D( self, pftc, pinds )
        class(matcher_gpu_pass),     intent(inout) :: self
        class(polarft_calc), target, intent(inout) :: pftc
        integer,                     intent(in)    :: pinds(:)
        class(rows_batch), allocatable :: batch
        integer,           allocatable :: kinds(:)
        real(dp),          allocatable :: priors(:)
        real(real64) :: t0
        integer      :: np, j, r, i
        if( .not. self%l_rows ) return
        t0        = omp_get_wtime()
        s2D%row_n = 0
        np        = size(pinds)
        if( np > size(s2D%row_corrs,2) ) THROW_HARD('a batch larger than the rows'' room; score_rows2D')
        allocate(batch)
        batch%irefs = self%row_irefs
        allocate(kinds(np), source=0)
        allocate(priors(np), source=0._dp)
        call batch%cut(pftc, pinds, kinds, priors, 0)
        call pftc%match(batch%ntiles, batch%tiles(:,1:batch%ntiles), batch)
        ! the tiles hold the particles by half: order gives each its place in the batch
        !$omp parallel do default(shared) private(j,i,r) proc_bind(close) schedule(static)
        do j = 1, np
            i = batch%order(j)
            do r = 1, size(self%row_irefs)
                s2D%row_corrs(self%row_irefs(r),i) = exp(-max(0., batch%lows(r,j)))
                s2D%row_inpls(self%row_irefs(r),i) = batch%irots(r,j)
            enddo
        enddo
        !$omp end parallel do
        s2D%row_n        = np
        self%rows_scored = self%rows_scored + int(np, int64) * int(size(self%row_irefs), int64)
        self%rows_secs   = self%rows_secs + (omp_get_wtime() - t0)
        deallocate(batch, kinds, priors)
    end subroutine score_rows2D

    ! Each particle's best pose of a matched batch: the least loss of its references at the stored shift and of its
    ! refined pairs, the stored shift where they are equal; widths: the kept pair's shift width, negative for a stored shift
    subroutine keep_poses( self, batch, widths )
        class(matcher_gpu_pass), intent(in)  :: self
        class(rows_batch),       intent(in)  :: batch
        real, optional,          intent(out) :: widths(:)
        real    :: loss
        integer :: i, j, l, r
        if( present(widths) ) widths = -1.
        !$omp parallel do default(shared) private(i,j,l,r,loss) proc_bind(close) schedule(static)
        do j = 1, size(batch%order)
            i                   = batch%order(j)
            r                   = minloc(batch%dists(:,j), dim=1)
            loss                = batch%dists(r,j)
            s3D%pose_inpls(i)   = batch%irots(r,j)
            s3D%pose_shs(:,i)   = 0.
            do l = 1, size(batch%pairs,2)
                if( nint(batch%pairs(PFTC_PAIR_REF,l,j)) < 1 ) cycle
                if( .not. (batch%pairs(PFTC_PAIR_LOSS,l,j) < loss) ) cycle
                r                 = nint(batch%pairs(PFTC_PAIR_REF,l,j))
                loss              = batch%pairs(PFTC_PAIR_LOSS,l,j)
                s3D%pose_inpls(i) = nint(batch%pairs(PFTC_PAIR_ROT,l,j))
                s3D%pose_shs(:,i) = batch%pairs(PFTC_PAIR_X:PFTC_PAIR_Y,l,j)
                if( present(widths) ) widths(i) = batch%pairs(PFTC_PAIR_WIDTH,l,j)
            enddo
            s3D%pose_refs(i)  = self%row_irefs(r)
            s3D%pose_corrs(i) = exp(-max(0., loss))
        enddo
        !$omp end parallel do
    end subroutine keep_poses

    ! a tile's terms with nothing to draw: every reference's variate takes the first rotation of its least loss, and
    ! the pool of a search with shifts is the references of the least such losses
    subroutine rows_gather( self, itile, n, x, wc, scalars, variates )
        class(rows_batch), intent(inout) :: self
        integer,           intent(in)    :: itile, n
        real,              intent(inout) :: x(:,:,:,:), wc(:,:,:), scalars(:,:), variates(:,:)
        integer :: f, b, r
        f = self%first(itile)
        call self%calc%match_terms(n, self%iptcls(f:f+n-1), 0, self%irefs(1:0), self%tiles(PFTC_TILE_MAP,itile),&
            &self%tiles(PFTC_TILE_CENTRING,itile), self%priors(f:f+n-1), x, wc, scalars, variates)
        scalars(PFTC_SC_TEMP,1:n) = ROWS_ARGMIN_TEMP
        variates(:,1:n)           = ROWS_ARGMIN_VARIATE
        if( .not. allocated(self%norow) ) return
        do b = 1, n
            do r = 1, size(self%irefs)
                if( self%norow(r,self%order(f+b-1)) ) variates(r,b) = -1.
            enddo
        enddo
    end subroutine rows_gather

    ! the most the devices held resident so far, kept for the pass's record
    subroutine note_resident( self )
        class(matcher_gpu_pass), intent(inout) :: self
        if( self%route%on_gpu() ) self%resident = max(self%resident, self%budget%resident_top_bytes())
    end subroutine note_resident

    logical function on_gpu( self )
        class(matcher_gpu_pass), intent(in) :: self
        on_gpu = self%route%on_gpu()
    end function on_gpu

    ! After the pass's last use of the card (the calculators' devices killed, the insertion done or skipped): the
    ! particles' devices dropped and the session closed. The route, the budget and the traffic stay for the record
    subroutine release( self )
        class(matcher_gpu_pass), intent(inout) :: self
        call self%drop_particles
        call self%session%kill
    end subroutine release

    subroutine kill( self )
        class(matcher_gpu_pass), intent(inout) :: self
        call self%release
        call self%budget%kill
        call self%route%kill
        call self%traffic%kill
        self%resident = 0_int64
        self%l_match  = .false.
        self%l_view   = .false.
        self%l_rows   = .false.
        self%l_poses  = .false.
        self%pose_ncap = 0
        if( allocated(self%row_irefs) ) deallocate(self%row_irefs)
        if( allocated(self%kernel_cache) ) deallocate(self%kernel_cache)
    end subroutine kill

end module simple_matcher_gpu_pass
