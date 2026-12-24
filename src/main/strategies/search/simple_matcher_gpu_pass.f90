!@descr: a matcher pass's use of the GPU: its route, its budget, its traffic, and which of its steps run on the card
! One object a pass. It looks at the node when the key asks for the GPU, takes this part's share of the device,
! makes the devices of the steps that have a GPU form and hands each to the calculator that owns the step. The
! route, the budget and the traffic outlive those calculators; the pass's record is written from them.
module simple_matcher_gpu_pass
use, intrinsic :: iso_fortran_env,   only: int64, real64
use omp_lib,                         only: omp_get_wtime
use simple_defs,                     only: logfhandle, dp
use simple_defs_pftc,                only: PFTC_SC_TEMP, PFTC_MAP_WINDOW, PFTC_MAP_DISK, PFTC_MAP_CENTRED, PFTC_MAP_CENTRING, PFTC_TILE_MAP,&
    &PFTC_TILE_CENTRING, PFTC_PAIR_LOSS, PFTC_PAIR_ROT, PFTC_PAIR_X, PFTC_PAIR_Y, PFTC_PAIR_REF
use simple_error,                    only: simple_exception
use simple_allocation_record,        only: allocation_record
use simple_builder,                  only: builder
use simple_compute_route,            only: compute_route
use simple_eul_prob_fill_flow,       only: eul_prob_fill_flow, flow_batch
use simple_eul_prob_tab,             only: eul_prob_tab, eul_prob_fill_base
use simple_eul_prob_tab_neigh,       only: eul_prob_tab_neigh
use simple_eul_prob_tab_utils,       only: disk_radius_px, map_prior_weight, shift_needs_disk
use simple_gpu_budget,               only: gpu_budget, gpu_share_count
use simple_gpu_device,               only: gpu_session
use simple_gpu_open,                 only: open_gpu_route
use simple_gpu_traffic,              only: gpu_traffic
use simple_matcher_gpu_ptcls,        only: gpu_ptcl_flow
use simple_oris,                     only: oris
use simple_parameters,               only: parameters
use simple_pftc_device,              only: pftc_match_device, pftc_shift_lattice
use simple_pftc_device_factory,      only: make_pftc_match_device
use simple_pftc_view_device,         only: pftc_view_device
use simple_pftc_view_device_factory, only: make_pftc_view_device
use simple_polarft_calc,             only: polarft_calc
use simple_strategy3D_alloc,         only: s3D
implicit none

public :: matcher_gpu_pass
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
    integer(int64)                    :: rows_scored = 0_int64
    real(real64)                      :: rows_secs   = 0._real64
  contains
    procedure :: new
    procedure :: load_match
    procedure :: load_rows
    procedure :: score_rows
    procedure, private :: keep_poses
    procedure :: load_particles
    procedure :: drop_particles
    procedure :: note_resident
    procedure :: on_gpu
    procedure :: release
    procedure :: kill
end type matcher_gpu_pass

contains

    ! The route of a pass and, on the GPU route, the devices of its steps: l_match the dense table's match (the
    ! polar calculator adopts the matching device), l_view the view solves' cost (the view calculator adopts its
    ! device and loads its references), l_rows the classic search's scores (the matching device, as load_rows loads
    ! it), l_poses with l_rows: an exhaustive search with shifts, of which each particle's best pose comes back. After
    ! the calculators are made, before the references are memoised. The route is the mlx key's; a planned part (alloc)
    ! shares the device with the lanes admitted, any other with the parts that run at once
    subroutine new( self, params, build, l_match, l_view, l_rows, l_poses, alloc )
        class(matcher_gpu_pass),  target,   intent(inout) :: self
        class(parameters),                  intent(in)    :: params
        class(builder),                     intent(inout) :: build
        logical,                            intent(in)    :: l_match, l_view, l_rows, l_poses
        class(allocation_record), optional, intent(in)    :: alloc
        class(pftc_match_device), allocatable :: match_device
        class(pftc_view_device),  allocatable :: view_device
        character(len=:),         allocatable :: message, kernel_cache
        integer(int64) :: cache_cap, share
        integer        :: status, nshare
        call self%kill
        call self%traffic%new
        self%rows_scored = 0_int64
        self%rows_secs   = 0._real64
        if( .not. (l_match .or. l_view .or. l_rows) )then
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
            &kernel_cache=kernel_cache, share_bytes=share)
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
            if( self%l_match .or. self%l_poses .or. (self%l_rows .and. .not. params%l_doshift) ) call self%load_particles(params, build)
        endif
        if( self%route%refused() ) THROW_HARD(self%route%why())
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
        if( self%route%on_gpu() )then
            write(logfhandle,'(A)') '>>> GPU BUDGET       '//self%budget%describe()
            if( len(kernel_cache) > 0 ) write(logfhandle,'(A)') '>>> GPU KERNEL CACHE '//kernel_cache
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
        if( trim(params%oritype) /= 'ptcl3D' .or. params%l_cart_refine ) return
        allocate(gpu_ptcl_flow :: self%ptcls)
        call self%ptcls%new(self%session, self%budget, self%traffic, status, message)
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
            write(logfhandle,'(A)') '>>> GPU DEVICE       '//build%pftc%describe_matcher()
            write(logfhandle,'(A)') '>>> FILL ROUTE       '//route
            call self%note_resident
            return
        endif
        message = 'the matching device refused the pass: '//message
        if( self%route%required() ) THROW_HARD(message)
        call build%pftc%drop_matcher
        self%l_match = .false.
        if( .not. self%l_view ) call self%route%fall_back(message)
        write(logfhandle,'(A)') '>>> COMPUTE ROUTE    '//self%route%describe()
    end subroutine load_match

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
    ! parallel region
    subroutine score_rows( self, params, pftc, os, pinds, first )
        class(matcher_gpu_pass),     intent(inout) :: self
        class(parameters),           intent(in)    :: params
        class(polarft_calc), target, intent(inout) :: pftc
        class(oris),                 intent(in)    :: os
        integer,                     intent(in)    :: pinds(:), first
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
        allocate(kinds(np), source=0)
        allocate(priors(np), source=0._dp)
        ncap = 0
        if( self%l_poses )then
            ncap     = min(params%nspace, max(1, params%npeaks_inpl)) * (size(self%row_irefs) / params%nspace)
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
            call self%keep_poses(batch)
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

    ! Each particle's best pose of a matched batch: the least loss of its references at the stored shift and of its
    ! refined pairs, the stored shift where they are equal
    subroutine keep_poses( self, batch )
        class(matcher_gpu_pass), intent(in) :: self
        class(rows_batch),       intent(in) :: batch
        real    :: loss
        integer :: i, j, l, r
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
        integer :: f
        f = self%first(itile)
        call self%calc%match_terms(n, self%iptcls(f:f+n-1), 0, self%irefs(1:0), self%tiles(PFTC_TILE_MAP,itile),&
            &self%tiles(PFTC_TILE_CENTRING,itile), self%priors(f:f+n-1), x, wc, scalars, variates)
        scalars(PFTC_SC_TEMP,1:n) = ROWS_ARGMIN_TEMP
        variates(:,1:n)           = ROWS_ARGMIN_VARIATE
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
        if( allocated(self%row_irefs) ) deallocate(self%row_irefs)
    end subroutine kill

end module simple_matcher_gpu_pass
