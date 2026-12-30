!@descr: routines for anisotroic (patched) CTF estimation
module simple_ctf_estimate_fit
use simple_core_module_api
use simple_image,             only: image, fft_noshift_stack, dampen_central_cross
use simple_ctf,               only: ctf
use simple_ctf_estimate_cost, only: ctf_grid_costs, ctf_abs_costs, ctf_fit_sums, ctf_fit_terms
use simple_opt_spec,          only: opt_spec
use simple_opt_de,            only: opt_de
use simple_rnd,               only: rnd_key, rnd_draw_key, RND_FAM_EVOLUTION
use simple_lm_solver,         only: lm_state, lm_box_problem, lm_options, LM_TRIAL
use simple_math,              only: nsum_blocks, sum_block_range
use simple_memoize_ft_maps,   only: memoize_ft_maps, ft_map_spafreqsq, ft_map_astigang
use simple_starfile_wrappers
use CPlot2D_wrapper_module
use simple_timer
implicit none

public :: ctf_estimate_fit, run_all_ctf_estimate_fit_tests
private
#include "simple_local_flags.inc"

real,           parameter :: TOL = 1.e-5
integer,        parameter :: NSTEPS     = 200, NBINS=6, POLYDIM = 10
integer(int64), parameter :: TILE_BATCH_BYTES = 4294967296_int64
! a defocus bin's evolution: the trials it may take, and those it builds from its population as it stands and
! has scored together, after which the tolerance is tested
integer,        parameter :: EVOL_MAXTRIALS = 400, EVOL_BLOCK = 103
! the continuous fits: the trial points a solve may take, and its stops (relative, in machine epsilons of the
! cost; on the free gradient)
integer,        parameter :: CONT_MAXROUNDS = 62
real(dp),       parameter :: CONT_FACTR = 1.e7_dp, CONT_PGTOL = 1.e-5_dp
logical,        parameter :: DEBUG_HERE = .false.
integer :: glob_count = 0 ! debug only

type ctf_estimate_fit
    private
    class(image),    pointer     :: micrograph
    real,            allocatable :: tiles(:,:,:)     ! the tiles' amplitude spectra, origin at the centre pixel, the tile index last
    real,            allocatable :: rows(:,:)        ! spectra over the mask's pixels: the micrograph's (0), then a patch a column
    real,            allocatable :: sq_msk(:)        ! the squared spatial frequency of a pixel of the mask
    real,            allocatable :: ang_msk(:)       ! and its angle
    real,            allocatable :: sq1d(:)          ! the squared spatial frequency of a shell of the 1D spectrum
    type(image)                  :: pspec            ! all micrograph powerspec
    type(image)                  :: pspec_ctf        ! CTF powerspec
    type(image)                  :: pspec4ctfres     ! powerspec for CTFres calculation
    type(ctf)                    :: tfun             ! transfer function object
    type(ctfparams)              :: parms            ! for storing ctf parameters
    type(ctfparams), allocatable :: parms_patch(:,:) ! for storing patch ctf parameters
    type(rnd_key)                :: draw_scope       ! the key of the micrograph's draws, the draw's own fields apart
    real,            allocatable :: roavg_spec1d(:)  ! 1D rotational average spectrum
    integer,         allocatable :: inds_msk(:,:)    ! indices of pixels within resolution mask
    integer,         allocatable :: tiles_centers(:,:,:)          ! location of tiles centers
    logical,         allocatable :: cc_msk(:,:,:)                 ! redundant (including Friedel symmetry) resolution mask
    logical,         allocatable :: resmsk1D(:)                   ! 1D resolution mask
    integer,         allocatable :: centers(:,:,:)
    real(dp)                     :: polyx(POLYDIM), polyy(POLYDIM)
    real                         :: smpd            = 0.
    real                         :: df_lims(2)      = [DFMIN_DEFAULT, DFMAX_DEFAULT] ! defocus range
    real                         :: df_step         = 0.05        ! defocus step for grid search
    real                         :: astigtol        = 0.05        ! tolerated astigmatism
    real                         :: phshift_lims(2) = [0., PI]    ! phase-shift fitting range (radians)
    real                         :: phshift_step    = 0.174532925 ! initial phase grid step (radians)
    real                         :: hp              = 0. ! high-pass limit
    real                         :: lp              = 0. ! low-pass limit
    real                         :: cc_fit          = -1.
    real                         :: ctfres          = -1.
    real                         :: icefrac         = 0.
    integer                      :: box             = 0  ! box size
    integer                      :: ntiles(2)       = 0  ! # tiles along x/y
    integer                      :: ntiles_batch    = 0  ! tiles transformed together
    integer(int64)               :: batch_bytes     = TILE_BATCH_BYTES ! what a batch of tiles may take in bytes
    integer                      :: ntotpatch       = 0
    integer                      :: npatches(2)     = 0
    integer                      :: flims(3,2)      = 0  ! fourier dimensions
    integer                      :: flims1d(2)      = 0  ! fourier dimensions
    integer                      :: freslims1d(2)   = 0  ! fourier dimensions
    integer                      :: ldim_box(3)     = 0  ! box logical dimensions
    integer                      :: ldim_mic(3)     = 0  ! logical dimensions
    integer                      :: npix_msk        = 0  ! # pixels in non-redudant resolution mask
    logical                      :: exists          = .false.
    integer                      :: grid_scores = 0, de_scores = 0, continuous_evals = 0
    ! of the continuous fits in lockstep: the rounds, and the fits that ended on the bound of rounds
    integer                      :: cont_rounds = 0, cont_on_bound = 0
    ! of the evolutions in lockstep: the rounds, and the bins that took their whole budget of trials
    integer                      :: de_rounds = 0, de_on_budget = 0
    ! benchmarking (L_BENCH_GLOB): wall seconds of the fit's steps
    real(dp)                     :: rt_setup = 0._dp, rt_tiles = 0._dp, rt_mean = 0._dp, rt_prep = 0._dp, rt_grid = 0._dp
    real(dp)                     :: rt_refine = 0._dp, rt_ctfres = 0._dp, rt_ice = 0._dp, rt_patch = 0._dp
  contains
    ! constructor
    procedure          :: new
    procedure          :: read_doc
    ! getters
    procedure          :: get_ccfit
    procedure          :: get_pspec
    procedure          :: get_ctfres
    procedure          :: get_icefrac
    procedure, private :: get_parms
    procedure          :: get_astig
    ! CTF fitting
    procedure, private :: gen_resmsk
    procedure, private :: gen_tiles
    procedure          :: fit
    procedure, private :: mic2spec
    procedure, private :: to_row
    procedure, private :: srch
    procedure, private :: evolve
    procedure, private :: fit_rows
    procedure, private :: rows_terms
    procedure          :: fit_patches
    procedure, private :: norm_pspec
    procedure, private :: dampen_pspec4srch
    procedure, private :: gen_roavspec1d
    procedure, private :: subtr_backgr
    ! scoring, display & output
    procedure          :: plot_ctf
    procedure          :: write_doc
    procedure, private :: calc_ctfres
    procedure, private :: shell_average
    procedure, private :: shell_row
    procedure, private :: calc_icefrac
    procedure          :: write_diagnostic
    procedure, private :: ctf2pspecimg
    ! polynomial fitting
    procedure, private :: fit_polynomial
    procedure, private :: pix2poly
    procedure          :: pix2polyvals
    ! benchmark record
    procedure          :: bench_counts
    procedure          :: bench_timings
    procedure          :: get_npatches
    ! destructor
    procedure          :: kill
end type ctf_estimate_fit

interface
    ! white-box tests (submodule simple_ctf_estimate_fit_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_ctf_estimate_fit_tests()
    end subroutine run_all_ctf_estimate_fit_tests
end interface

contains

    subroutine new( self, micrograph, box, parms, dfrange, resrange, astigtol_in, phshift_lims, phshift_step, draw_scope )
        class(ctf_estimate_fit), intent(inout) :: self
        class(image), target,    intent(inout) :: micrograph      ! all micrograph powerspec
        integer,                 intent(in)    :: box
        class(ctfparams),        intent(in)    :: parms
        real,                    intent(in)    :: dfrange(2)      ! defocus range, [30.0,5.0] default
        real,                    intent(in)    :: resrange(2)     ! resolution range, [30.0,5.0] default
        real,                    intent(in)    :: astigtol_in     ! tolerated astigmatism, 0.05 microns default
        real,                    intent(in)    :: phshift_lims(2) ! phase-shift range (radians)
        real,                    intent(in)    :: phshift_step    ! phase-shift grid step (radians)
        type(rnd_key),           intent(in)    :: draw_scope      ! the key of the micrograph's draws: the seed, the pass, the micrograph
        integer(timer_int_kind) :: t_tot, t
        integer                 :: i,j,sh
        call self%kill
        if( L_BENCH_GLOB ) t_tot = tic()
        ! set constants
        self%parms%smpd         = parms%smpd
        self%parms%cs           = parms%Cs
        self%parms%kv           = parms%kV
        self%parms%fraca        = parms%fraca
        self%parms%phshift      = canonical_phshift(parms%phshift)
        self%parms%l_fit_phshift= parms%l_fit_phshift
        if( phshift_lims(1) < 0. .or. phshift_lims(1) >= TWOPI )then
            THROW_HARD('Phase-shift minimum must be in [0,2pi); new')
        endif
        if( phshift_lims(2) < 0. .or. phshift_lims(2) > TWOPI )then
            THROW_HARD('Phase-shift maximum must be in [0,2pi]; new')
        endif
        if( phshift_lims(1) > phshift_lims(2) ) THROW_HARD('Invalid phase-shift range; new')
        if( phshift_step <= 0. ) THROW_HARD('Phase-shift step must be positive; new')
        self%phshift_lims = phshift_lims
        ! Keep the interval half-open so the two ends never denote the same phase.
        ! The fitting objective is |CTF|, which is pi-periodic, so a window spanning
        ! pi or more admits two solutions a pi apart that score identically but give
        ! transfer functions of opposite sign; a narrower window pins the branch.
        ! The window is validated once per run in simple_parameters.
        if( self%phshift_lims(2) >= TWOPI ) self%phshift_lims(2) = nearest(TWOPI, -1.)
        self%phshift_step = phshift_step
        self%draw_scope   = draw_scope
        self%micrograph => micrograph
        call self%micrograph%ifft
        self%smpd     = self%micrograph%get_smpd()
        self%ldim_mic = self%micrograph%get_ldim()
        if( resrange(1) > resrange(2) )then
            self%hp = resrange(1)
            self%lp = max(2.*self%smpd,resrange(2))
        else
            THROW_HARD('invalid resolution range; new')
        endif
        ! spectrum
        self%box      = box
        self%ldim_box = [self%box,self%box,1]
        call self%pspec%new(self%ldim_box, self%smpd)
        call self%pspec_ctf%new(self%ldim_box, self%smpd)
        self%flims      = self%pspec%loop_lims(3) ! redundant
        self%flims1d    = [0,maxval(abs(self%flims(1:2,:)))]
        self%freslims1d = [self%pspec%get_find(self%hp),min(self%pspec%get_find(self%lp),self%pspec%get_nyq())]
        allocate(self%roavg_spec1d(self%flims1d(1):self%flims1d(2)),source=0.)
        allocate(self%resmsk1D(self%flims1d(1):self%flims1d(2)), source=.false.)
        do sh = self%freslims1d(1),self%freslims1d(2)
            self%resmsk1D(sh) = .true.
        enddo
        call memoize_ft_maps(self%ldim_box, self%smpd)
        ! generate windows
        if( L_BENCH_GLOB ) t = tic()
        call self%gen_tiles
        if( L_BENCH_GLOB ) self%rt_tiles = toc(t)
        ! init patches power spectra images
        if( all(self%ntiles>2) )then
            if( is_even(self%ntiles(1)) )then
                self%npatches(1) = self%ntiles(1)/2
            else
                self%npatches(1) = (self%ntiles(1)-1)/2
            endif
            if( is_even(self%ntiles(2)) )then
                self%npatches(2) = self%ntiles(2)/2
            else
                self%npatches(2) = (self%ntiles(2)-1)/2
            endif
            allocate(self%centers(self%npatches(1),self%npatches(2),2),&
                &self%parms_patch(self%npatches(1),self%npatches(2)))
            do i = 1,self%npatches(1)
                do j = 1,self%npatches(2)
                    if( is_even(self%ntiles(1)) )then
                        self%centers(i,j,1) = nint(0.5*(self%tiles_centers(2*i-1,1,1)+self%tiles_centers(2*i,1,1)))
                    else
                        self%centers(i,j,1) = self%tiles_centers(2*i,1,1)
                    endif
                    if( is_even(self%ntiles(2)) )then
                        self%centers(i,j,2) = nint(0.5*(self%tiles_centers(1,2*j-1,2)+self%tiles_centers(1,2*j,2)))
                    else
                        self%centers(i,j,2) = self%tiles_centers(1,2*j,2)
                    endif
                enddo
            enddo
            self%ntotpatch = product(self%npatches)
        else
            self%ntotpatch = 0
        endif
        ! search related
        if( dfrange(1) < dfrange(2) )then
            self%df_lims = dfrange
            self%df_step = (self%df_lims(2)-self%df_lims(1)) / real(NSTEPS)
        else
            THROW_HARD('invalid defocus range; new')
        endif
        self%astigtol = astigtol_in
        ! construct CTF objects
        self%tfun = ctf(self%parms%smpd, self%parms%kV, self%parms%Cs, self%parms%fraca)
        ! generate correlation mask
        call self%gen_resmsk
        allocate(self%rows(self%npix_msk,0:self%ntotpatch))
        ! random seed
        call seed_rnd
        self%exists = .true.
        if( L_BENCH_GLOB ) self%rt_setup = toc(t_tot) - self%rt_tiles
    end subroutine new

    ! constructor for reading and evaluating the polynomials only
    ! with routine pix2polyvals
    subroutine read_doc( self, fname )
        class(ctf_estimate_fit), intent(inout) :: self
        class(string),           intent(in)    :: fname
        type(oris) :: os
        integer    :: i
        if( nlines(fname) /= 3 ) THROW_HARD('Invalid document; read_doc')
        call os%new(3, is_ptcl=.false.)
        call os%read(fname)
        self%parms%smpd    = os%get(1,'smpd')
        self%parms%cs      = os%get(1,'cs')
        self%parms%kv      = os%get(1,'kv')
        self%parms%fraca   = os%get(1,'fraca')
        self%parms%dfx     = os%get_dfx(1)
        self%parms%dfy     = os%get_dfy(1)
        self%parms%angast  = os%get(1,'angast')
        self%parms%phshift = os%get(1,'phshift')
        self%parms%l_fit_phshift = .false.
        self%ntotpatch     = os%get_int(1,'npatch')
        self%ldim_mic      = [os%get_int(1,'xdim'), os%get_int(1,'ydim'), 1]
        ! polynomes
        do i = 1,POLYDIM
            self%polyx(i) = real(os%get(2,'px'//int2str(i)),dp)
            self%polyy(i) = real(os%get(3,'py'//int2str(i)),dp)
        enddo
        ! clean
        call os%kill
    end subroutine read_doc

    ! The tiles: half-overlapping boxes of the micrograph, each brought to zero mean and unit variance and its
    ! edge average zeroed, transformed a batch of tiles at a time. A tile is kept as the amplitudes of its
    ! transform with the origin at the box's centre pixel; tile (i,j) is number (i-1)*ntiles(2)+j
    subroutine gen_tiles( self )
        class(ctf_estimate_fit), intent(inout) :: self
        real,    pointer     :: pmic(:,:,:)
        complex, allocatable :: spec(:,:,:)
        real    :: ave, ep, var, edges_sum, edges_ave
        integer :: xind,yind, i,j,t,ib,h,k, firstx,lastx, firsty,lasty, npix, mh, ntot, first, nlive
        self%ntiles(1) = floor(real(self%ldim_mic(1))/real(self%box/2))
        self%ntiles(2) = floor(real(self%ldim_mic(2))/real(self%box/2))
        ntot   = product(self%ntiles)
        npix   = self%box*self%box
        ! a tile, first its window and then its amplitudes, and its half spectrum
        self%ntiles_batch = int(max(1_int64, min(int(ntot,int64), self%batch_bytes/(8_int64*npix))))
        allocate(self%tiles(self%box,self%box,ntot), self%tiles_centers(self%ntiles(1),self%ntiles(2),2),&
            &spec(self%box/2+1,self%box,self%ntiles_batch))
        firstx = 1
        lastx  = self%ldim_mic(1)-self%box+1
        firsty = 1
        lasty  = self%ldim_mic(2)-self%box+1
        mh     = self%box/2
        call self%micrograph%get_rmat_ptr(pmic)
        do first = 1,ntot,self%ntiles_batch
            nlive = min(self%ntiles_batch, ntot - first + 1)
            !$omp parallel do default(shared) private(i,j,t,ib,xind,yind,ave,ep,var,edges_sum,edges_ave) &
            !$omp schedule(static) proc_bind(close)
            do ib = 1,nlive
                t    = first + ib - 1
                i    = (t-1)/self%ntiles(2) + 1
                j    = t - (i-1)*self%ntiles(2)
                xind = firstx + floor(real((i-1)*(lastx-firstx))/real(self%ntiles(1)-1)) - 1
                yind = firsty + floor(real((j-1)*(lasty-firsty))/real(self%ntiles(2)-1)) - 1
                self%tiles_centers(i,j,:) = [xind,yind]+self%box/2+1
                self%tiles(:,:,t) = pmic(xind+1:xind+self%box,yind+1:yind+self%box,1)
                ! zero mean and unit variance, by the corrected two-pass formula
                ave         = sum(self%tiles(:,:,t)) / real(npix)
                self%tiles(:,:,t) = self%tiles(:,:,t) - ave
                ep          = sum(self%tiles(:,:,t))
                var         = sum(self%tiles(:,:,t)**2.0)
                var         = (var-ep**2./real(npix))/(real(npix)-1.)
                if( is_a_number(var) )then
                    if( var > 0. ) self%tiles(:,:,t) = self%tiles(:,:,t) / (sqrt(var))
                endif
                ! the average of the edge pixels zeroed
                edges_sum = sum(self%tiles(:,1,t))
                edges_sum = edges_sum + sum(self%tiles(:,self%box,t))
                edges_sum = edges_sum + sum(self%tiles(1,:,t))
                edges_sum = edges_sum + sum(self%tiles(self%box,:,t))
                edges_ave = edges_sum / real(4*self%box)
                if( abs(edges_ave) > TINY ) self%tiles(:,:,t) = self%tiles(:,:,t) - edges_ave
            enddo
            !$omp end parallel do
            call fft_noshift_stack(self%tiles(:,:,first:first+nlive-1), spec(:,:,:nlive))
            ! The amplitudes, a negative h read from its Friedel mate. The last column holds the component at
            ! h = box/2, written over the one before it: the layout every reader of a tile has
            !$omp parallel do default(shared) private(ib,t,h,k) schedule(static) proc_bind(close)
            do ib = 1,nlive
                t = first + ib - 1
                do k = -mh,mh-1
                    do h = -mh,-1
                        self%tiles(h+mh+1,k+mh+1,t) = abs(spec(-h+1,-k+1+merge(self%box,0,-k<0),ib))
                    end do
                    do h = 0,mh
                        self%tiles(min(h+mh+1,self%box),k+mh+1,t) = abs(spec(h+1,k+1+merge(self%box,0,k<0),ib))
                    end do
                end do
            end do
            !$omp end parallel do
        end do
    end subroutine gen_tiles

    ! GETTERS

    real function get_ctfres( self )
        class(ctf_estimate_fit), intent(inout) :: self
        get_ctfres = self%ctfres
    end function get_ctfres

    real function get_ccfit(self)
        class(ctf_estimate_fit), intent(inout) :: self
        get_ccfit = self%cc_fit
    end function get_ccfit
    
    real function get_icefrac(self)
        class(ctf_estimate_fit), intent(inout) :: self
        get_icefrac = self%icefrac
    end function get_icefrac

    real function get_astig(self)
        class(ctf_estimate_fit), intent(inout) :: self
        if(self%parms%dfx .ne. 0.0 .and. self%parms%dfy .ne. 0.0 ) then
            get_astig = abs(self%parms%dfx - self%parms%dfy) / abs((self%parms%dfx + self%parms%dfy) / 2)
        else
            get_astig = 0.0
        end if
    end function get_astig
    
    ! for visualization
    subroutine get_pspec(self, pspec_out)
        class(ctf_estimate_fit), intent(inout) :: self
        class(image),            intent(inout) :: pspec_out
        real, pointer :: prmat(:,:,:)
        call pspec_out%copy(self%pspec)
        call pspec_out%get_rmat_ptr(prmat)
        call self%norm_pspec(prmat(:,:,1))
    end subroutine get_pspec

    subroutine get_parms(self, ctfparms)
        class(ctf_estimate_fit), intent(inout) :: self
        class(ctfparams),        intent(inout) :: ctfparms
        ctfparms%smpd    = self%parms%smpd
        ctfparms%cs      = self%parms%cs
        ctfparms%kv      = self%parms%kv
        ctfparms%fraca   = self%parms%fraca
        ctfparms%dfx     = self%parms%dfx
        ctfparms%dfy     = self%parms%dfy
        ctfparms%angast  = self%parms%angast
        ctfparms%phshift = canonical_phshift(self%parms%phshift)
        ctfparms%l_fit_phshift = self%parms%l_fit_phshift
    end subroutine get_parms

    ! DOERS

    !  Performs initial grid search & 2D refinement, calculate stats
    subroutine fit( self, parms, ctfresthreshold, nano)
        class(ctf_estimate_fit), intent(inout) :: self
        type(ctfparams),         intent(inout) :: parms
        real,                    intent(in)    :: ctfresthreshold
        logical, optional,       intent(in)    :: nano
        real, pointer :: prmat(:,:,:)
        integer                 :: freslims1d(2)
        integer(timer_int_kind) :: t
        logical                 :: l_nano
        l_nano = .false.
        if( present(nano) ) l_nano = nano
        ! generate spectrum from tiles
        if( L_BENCH_GLOB ) t = tic()
        call self%mic2spec(self%pspec)
        if( L_BENCH_GLOB )then
            self%rt_mean = toc(t)
            t = tic()
        endif
        self%pspec4ctfres = self%pspec
        if( self%parms%l_fit_phshift ) call self%dampen_pspec4srch(self%pspec)
        ! generate & normalize 1D spectrum
        call self%gen_roavspec1d
        ! normalize 2D spectrum with respect to resolution range
        call self%pspec%get_rmat_ptr(prmat)
        call self%norm_pspec(prmat(:,:,1))
        call self%to_row(prmat(:,:,1), self%rows(:,0))
        if( L_BENCH_GLOB ) self%rt_prep = toc(t)
        ! 1D grid search with rotational average + 3/4D refinement
        call self%srch
        self%parms%phshift = canonical_phshift(self%parms%phshift)
        ! calculate CTF stats
        if( L_BENCH_GLOB ) t = tic()
        call self%calc_ctfres(ctfresthreshold)
        if( L_BENCH_GLOB )then
            self%rt_ctfres = toc(t)
            t = tic()
        endif
        ! calculate ice stats
        freslims1d = self%freslims1d ! needs to be preserved for visualization
        call self%calc_icefrac
        self%freslims1d = freslims1d
        if( L_BENCH_GLOB ) self%rt_ice = toc(t)
        ! output
        parms%dfx          = self%parms%dfx
        parms%dfy          = self%parms%dfy
        parms%angast       = self%parms%angast
        parms%phshift      = canonical_phshift(self%parms%phshift)
        parms%l_fit_phshift = self%parms%l_fit_phshift
    end subroutine fit

    ! Patch based refinement: a patch's spectrum is the sum of the tiles weighted by a Gaussian of their distance
    ! from its centre, prepared as the micrograph's is; every patch then fits its two defoci within a micron of
    ! the micrograph's
    subroutine fit_patches( self )
        class(ctf_estimate_fit), intent(inout) :: self
        type(ctfparams) :: patch_parms(self%ntotpatch)
        real, allocatable :: spec(:,:,:)
        real                    :: limits(2,2), cc(self%ntotpatch), sumw, w, dist
        integer                 :: pi,pj,ip,i,j,ithr, irows(self%ntotpatch)
        integer(timer_int_kind) :: t
        if( self%ntotpatch <= 0 ) return
        if( L_BENCH_GLOB ) t = tic()
        limits(1,1) = max(self%df_lims(1),self%parms%dfx-1.)
        limits(1,2) = max(self%df_lims(1),self%parms%dfy-1.)
        limits(2,1) = min(self%df_lims(2),self%parms%dfx+1.)
        limits(2,2) = min(self%df_lims(2),self%parms%dfy+1.)
        ! the patches' rows; one work spectrum a thread
        allocate(spec(self%box,self%box,omp_get_max_threads()))
        !$omp parallel do collapse(2) default(shared) private(pi,pj,ip,ithr,sumw,i,j,w,dist) schedule(static) proc_bind(close)
        do pi=1,self%npatches(1)
            do pj=1,self%npatches(2)
                ip   = (pi-1)*self%npatches(2) + pj
                ithr = omp_get_thread_num() + 1
                sumw = 0.
                spec(:,:,ithr) = 0.
                do i = 1,self%ntiles(1)
                    do j = 1,self%ntiles(2)
                        dist = sqrt(real(sum((self%centers(pi,pj,:)-self%tiles_centers(i,j,:))**2.)))
                        w    = exp(-0.5*(dist/real(self%box))**2.)
                        if( w < 1.e-2 ) cycle
                        sumw = sumw + w
                        spec(:,:,ithr) = spec(:,:,ithr)+w*self%tiles(:,:,(i-1)*self%ntiles(2)+j)
                    enddo
                enddo
                spec(:,:,ithr) = spec(:,:,ithr)/sumw
                call dampen_central_cross(spec(:,:,ithr))
                call self%subtr_backgr(spec(:,:,ithr))
                call self%norm_pspec(spec(:,:,ithr))
                call self%to_row(spec(:,:,ithr), self%rows(:,ip))
            enddo
        enddo
        !$omp end parallel do
        ! every patch starts from the micrograph's fit and fits its two defoci, in lockstep
        do ip = 1,self%ntotpatch
            patch_parms(ip)               = self%parms
            patch_parms(ip)%l_fit_phshift = .false.
            irows(ip)                     = ip
        enddo
        call self%fit_rows(2, irows, spread(limits, 3, self%ntotpatch), patch_parms, cc)
        do pi=1,self%npatches(1)
            do pj=1,self%npatches(2)
                self%parms_patch(pi,pj) = patch_parms((pi-1)*self%npatches(2) + pj)
            enddo
        enddo
        call self%fit_polynomial
        if( L_BENCH_GLOB ) self%rt_patch = toc(t)
    end subroutine fit_patches

    ! mic2spec calculates the average powerspectrum over a micrograph: the mean of the tiles in their order;
    !          the resulting spectrum has dampened central cross and subtracted background
    subroutine mic2spec( self, spec )
        class(ctf_estimate_fit), intent(inout) :: self
        class(image),            intent(inout) :: spec
        real, pointer :: prmat(:,:,:)
        integer :: t,ldim(3)
        ldim = spec%get_ldim()
        if( ldim(1)/=self%box .or. ldim(2)/= self%box .or. ldim(3)/=1 )then
            THROW_HARD('Incorrect dimensions; mic2spec')
        endif
        spec = 0.
        call spec%get_rmat_ptr(prmat)
        do t = 1,size(self%tiles,3)
            prmat(:,:,1) = prmat(:,:,1)+self%tiles(:,:,t)
        end do
        call spec%div(real(product(self%ntiles)))
        call spec%dampen_pspec_central_cross
        call self%subtr_backgr(prmat(:,:,1))
    end subroutine mic2spec

    ! a spectrum's values over the pixels of the resolution mask, in the mask's order
    pure subroutine to_row( self, spec, row )
        class(ctf_estimate_fit), intent(in)  :: self
        real,                    intent(in)  :: spec(:,:)
        real,                    intent(out) :: row(:)
        integer :: l, cenbox
        cenbox = self%box/2+1
        do l = 1,self%npix_msk
            row(l) = spec(self%inds_msk(1,l)+cenbox, self%inds_msk(2,l)+cenbox)
        end do
    end subroutine to_row

    subroutine dampen_pspec4srch( self, pspec )
        class(ctf_estimate_fit), intent(inout) :: self
        class(image),            intent(inout) :: pspec
        real    :: A, gsq, g, hsq, x
        integer :: lims(3,2),h,mh,k,mk, i,j
        A    = real(self%flims1d(2)**2)
        lims = pspec%loop_lims(3)
        mh   = abs(lims(1,1))
        mk   = abs(lims(2,1))
        do h = lims(1,1),lims(1,2)
            i   = min(max(1,h+mh+1), self%box)
            hsq = real(h**2)
            do k = lims(2,1),lims(2,2)
                j   = min(max(1,k+mk+1), self%box)
                gsq = (hsq + real(k**2)) / A
                if( gsq < 0.25 )then
                    g = sqrt(max(0., gsq))
                    x = min(1.0, max(0.0, sin(g*PI)))
                    call pspec%mul_rmat_at( i,j,1, x)
                endif
            end do
        end do
    end subroutine dampen_pspec4srch

    ! Normalize to zero mean and unit variance the reference power spectrum
    ! within the relevent resolution range
    subroutine norm_pspec( self, spec )
        class(ctf_estimate_fit), intent(in)    :: self
        real,                    intent(inout) :: spec(:,:)
        real(dp) :: avg, sdev
        avg  = sum(real(spec,dp),mask=self%cc_msk(:,:,1)) / real(self%npix_msk,dp)
        spec = spec-real(avg)
        sdev = sum(real(spec,dp)**2.d0,mask=self%cc_msk(:,:,1))
        sdev = dsqrt(sdev/real(self%npix_msk,dp))
        if(sdev <= TINY) sdev = 1.d0
        spec = spec/real(sdev)
    end subroutine norm_pspec

    ! Generates and normalize 1D rotational average spectrum
    subroutine gen_roavspec1d( self, center )
        class(ctf_estimate_fit), intent(inout) :: self
        logical, optional,       intent(in)    :: center
        real    :: cnt(self%flims1d(1):self%flims1d(2)),avg,sdev
        integer :: i,j,h,k, mh,mk, sh, shlim, n
        logical :: center_here
        center_here = .true.
        if( present(center) ) center_here = center
        ! spectrum 1D
        self%roavg_spec1d = 0.
        mh    = abs(self%flims(1,1))
        mk    = abs(self%flims(2,1))
        cnt   = 0
        shlim = nint(sqrt(real(self%flims1d(1)**2+self%flims1d(2)**2)))
        do h=self%flims(1,1),self%flims(1,2)
            i = min(max(1,h+mh+1),self%ldim_box(1))
            do k=self%flims(2,1),self%flims(2,2)
                sh = nint(sqrt(real(h*h+k*k)))
                if( sh > shlim )  cycle
                j = min(max(1,k+mk+1),self%ldim_box(2))
                self%roavg_spec1d(sh) = self%roavg_spec1d(sh)+self%pspec%get([i,j,1])
                cnt(sh) = cnt(sh)+1
            enddo
        enddo
        where( cnt > 0 ) self%roavg_spec1d = self%roavg_spec1d / real(cnt)
        ! pre_normalization
        n    = count(self%resmsk1D(self%freslims1d(1):self%freslims1d(2)))
        if( center_here )then
            avg = sum(self%roavg_spec1d(self%freslims1d(1):self%freslims1d(2)),&
                    &mask=self%resmsk1D(self%freslims1d(1):self%freslims1d(2))) / real(n)
        else
            avg = 0.
        endif
        sdev = sum((self%roavg_spec1d(self%freslims1d(1):self%freslims1d(2))-avg)**2.,&
                &mask=self%resmsk1D(self%freslims1d(1):self%freslims1d(2)))
        sdev = sqrt(sdev / real(n))
        if( sdev < TINY ) sdev = 1.
        do sh = self%freslims1d(1),self%freslims1d(2)
            if( self%resmsk1D(sh) )then
                self%roavg_spec1d(sh) = (self%roavg_spec1d(sh) - avg) / sdev
            else
                ! zeroing flagged shells
                self%roavg_spec1d(sh) = 0.
            endif
        enddo
    end subroutine gen_roavspec1d

    ! builds resolution dependent mask and indices for correlation calculation
    subroutine gen_resmsk( self )
        class(ctf_estimate_fit), intent(inout) :: self
        type(image) :: imgmsk
        integer     :: h,k, i,j, cnt, mh,mk, sh, cenbox
        mh = abs(self%flims(1,1))
        mk = abs(self%flims(2,1))
        cenbox = self%box/2+1
        ! resolution mask
        call imgmsk%new(self%ldim_box, self%smpd)
        call imgmsk%resmsk(self%hp, self%lp)
        self%cc_msk = imgmsk%bin2logical()
        ! ignores central cross
        self%cc_msk(self%box/2+1,:,1) = .false.
        self%cc_msk(:,self%box/2+1,1) = .false.
        ! takes into acount 1D resolution mask
        do h=self%flims(1,1),self%flims(1,2)
            i  = min(max(1,h+mh+1),self%box)
            do k=self%flims(2,1),self%flims(2,2)
                j  = min(max(1,k+mk+1),self%box)
                if( self%cc_msk(i,j,1) )then
                    sh = nint(sqrt(real(h*h+k*k)))
                    if( sh > self%flims1d(2) )then
                        self%cc_msk(i,j,1) = .false.
                    else
                        self%cc_msk(i,j,1) = self%resmsk1D(sh)
                    endif
                endif
            enddo
        enddo
        ! builds mask indices
        self%npix_msk = count(self%cc_msk)
        allocate(self%inds_msk(2,self%npix_msk))
        cnt = 0
        do i = 1,self%box
            h = i-cenbox
            do j = 1,self%box
                if( self%cc_msk(i,j,1) )then
                    cnt = cnt + 1
                    k   = j-cenbox
                    self%inds_msk(:,cnt) = [h,k]
                endif
            enddo
        enddo
        ! the memoised maps at the mask's pixels and at the shells of the 1D spectrum
        allocate(self%sq_msk(self%npix_msk), self%ang_msk(self%npix_msk), self%sq1d(self%freslims1d(1):self%freslims1d(2)))
        do cnt = 1,self%npix_msk
            self%sq_msk(cnt)  = ft_map_spafreqsq(self%inds_msk(1,cnt), self%inds_msk(2,cnt))
            self%ang_msk(cnt) = ft_map_astigang(self%inds_msk(1,cnt), self%inds_msk(2,cnt))
        enddo
        do sh = self%freslims1d(1),self%freslims1d(2)
            self%sq1d(sh) = ft_map_spafreqsq(sh, 0)
        enddo
        ! cleanup
        call imgmsk%kill
    end subroutine gen_resmsk

    ! make & write half-n-half diagnostic
    subroutine write_diagnostic( self, diagfname, nano )
        class(ctf_estimate_fit), intent(inout) :: self
        class(string),           intent(in)    :: diagfname
        logical, optional,       intent(in)    :: nano
        type(image) :: pspec_half_n_half, tmp
        logical     :: l_msk(1:self%box,1:self%box,1), l_nano
        integer     :: i,logicen
        l_nano = .false.
        if(present(nano)) l_nano = nano
        call self%ctf2pspecimg(self%pspec_ctf, self%parms%dfx, self%parms%dfy, &
            &self%parms%angast, self%parms%phshift)
        call self%pspec_ctf%norm()
        l_msk = self%cc_msk
        ! putting back central cross for display
        logicen = self%box/2+1
        l_msk(logicen+self%freslims1d(1):min(self%box,logicen+self%freslims1d(2)),logicen,1) = .true.
        do i = self%freslims1d(1),self%freslims1d(2)
            l_msk(min(self%box,logicen+i),logicen,1) = self%resmsk1D(i)
        enddo
        call self%pspec%before_after(self%pspec_ctf, pspec_half_n_half, l_msk)
        if( .not.l_nano ) call pspec_half_n_half%scale_pspec4viz
        if( self%box > GUI_PSPECSZ )then
            call pspec_half_n_half%fft
            call pspec_half_n_half%clip_inplace([GUI_PSPECSZ,GUI_PSPECSZ,1])
        else if( self%box < GUI_PSPECSZ )then
            tmp = pspec_half_n_half
            call pspec_half_n_half%zero_and_unflag_ft
            call tmp%fft
            call tmp%pad(pspec_half_n_half)
            pspec_half_n_half = tmp
            call tmp%kill
        endif
        call pspec_half_n_half%ifft
        call pspec_half_n_half%write_jpg(diagfname, norm=.true., quality=92)
        call pspec_half_n_half%kill
    end subroutine write_diagnostic

    ! 1D brute force over rotational average, every candidate scored in one batch
    subroutine srch( self )
        class(ctf_estimate_fit), intent(inout) :: self
        type(ctfparams) :: ctf_parms(NBINS)
        real, allocatable :: phases(:), grid(:,:)
        real                    :: dfs(NSTEPS), costs(NSTEPS), best_phases(NSTEPS), cc_fine(NBINS), df_best
        real                    :: limits(2,4,NBINS), half_range
        integer                 :: i, loc, start, end, step, cnt, iph, nphases, ndim, irows(NBINS)
        integer(timer_int_kind) :: t
        if( L_BENCH_GLOB ) t = tic()
        ! no astigmatism
        nphases = 1
        if( self%parms%l_fit_phshift )then
            ! the tolerance keeps a requested upper bound that lands on a grid node from
            ! being dropped by single-precision rounding of the quotient
            nphases = max(1, floor((self%phshift_lims(2)-self%phshift_lims(1))/self%phshift_step + 1.e-4)+1)
        endif
        self%grid_scores = NSTEPS * nphases
        self%de_scores = 0
        self%de_rounds        = 0
        self%de_on_budget     = 0
        self%continuous_evals = 0
        self%cont_rounds   = 0
        self%cont_on_bound = 0
        allocate(phases(nphases), grid(nphases,NSTEPS))
        phases = self%parms%phshift
        if( self%parms%l_fit_phshift )then
            do iph = 1,nphases
                phases(iph) = min(self%phshift_lims(2), self%phshift_lims(1)+real(iph-1)*self%phshift_step)
            enddo
        endif
        do i = 1,NSTEPS
            dfs(i) = self%df_lims(1) + real(i-1)*self%df_step
        enddo
        call ctf_grid_costs(self%parms, self%sq1d, self%roavg_spec1d(self%freslims1d(1):self%freslims1d(2)),&
            &self%resmsk1D(self%freslims1d(1):self%freslims1d(2)), dfs, phases, grid)
        ! a defocus takes its best phase, the first of equal ones
        costs       = grid(1,:)
        best_phases = self%parms%phshift
        if( self%parms%l_fit_phshift )then
            costs = huge(1.)
            do i = 1,NSTEPS
                do iph = 1,nphases
                    if( grid(iph,i) < costs(i) )then
                        costs(i)       = grid(iph,i)
                        best_phases(i) = phases(iph)
                    endif
                enddo
            enddo
        endif
        if( L_BENCH_GLOB )then
            self%rt_grid = toc(t)
            t = tic()
        endif
        ! 3/4D search over bins: their evolutions in lockstep, each from the best grid point of its bin
        step = ceiling(real(NSTEPS)/real(NBINS))
        cnt = 0
        do i = 1,NSTEPS,step
            cnt = cnt+1
            start = i
            end   = min(start+step-1,NSTEPS)
            loc   = start+minloc(costs(start:end),dim=1)-1
            df_best = dfs(loc)
            ctf_parms(cnt)         = self%parms
            ctf_parms(cnt)%dfx     = df_best
            ctf_parms(cnt)%dfy     = df_best
            ctf_parms(cnt)%angast  = 0.
            ctf_parms(cnt)%phshift = best_phases(loc)
        enddo
        call self%evolve(ctf_parms(:cnt))
        ! then their continuous fits, in lockstep on the micrograph's row
        half_range = 2.*max(self%astigtol, self%df_step)
        ndim       = merge(4, 3, self%parms%l_fit_phshift)
        limits     = 0.
        do i = 1,cnt
            limits(1,1,i) = max(self%df_lims(1),ctf_parms(i)%dfx - half_range)
            limits(1,2,i) = max(self%df_lims(1),ctf_parms(i)%dfy - half_range)
            limits(2,1,i) = min(self%df_lims(2),ctf_parms(i)%dfx + half_range)
            limits(2,2,i) = min(self%df_lims(2),ctf_parms(i)%dfy + half_range)
            limits(1,3,i) = ctf_parms(i)%angast - 30. ! degrees
            limits(2,3,i) = ctf_parms(i)%angast + 30.
            if( self%parms%l_fit_phshift )then
                limits(1,4,i) = max(self%phshift_lims(1), ctf_parms(i)%phshift - max(PI/6.,self%phshift_step))
                limits(2,4,i) = min(self%phshift_lims(2), ctf_parms(i)%phshift + max(PI/6.,self%phshift_step))
            endif
        enddo
        irows = 0
        call self%fit_rows(ndim, irows(:cnt), limits(:,:ndim,:cnt), ctf_parms(:cnt), cc_fine(:cnt))
        do i = 1,cnt
            call self%tfun%apply_convention(ctf_parms(i)%dfx,ctf_parms(i)%dfy,ctf_parms(i)%angast)
        enddo
        ! the best fit, the first of equal ones
        loc = maxloc(cc_fine(:cnt),dim=1)
        self%parms  = ctf_parms(loc)
        self%cc_fit = cc_fine(loc)
        if( L_BENCH_GLOB ) self%rt_refine = toc(t)
    end subroutine srch

    ! The evolutions of the defocus bins on the micrograph's row, in lockstep: bin i starts from parms(i) and
    ! leaves its best member there, and what the bins that have not stopped hand out, their members and then a
    ! block of trials each, is scored together. A bin's draws are keyed by the bin, so that the bins evolve as
    ! each would alone.
    subroutine evolve( self, parms )
        class(ctf_estimate_fit), intent(inout) :: self
        type(ctfparams),         intent(inout) :: parms(:)
        type(opt_spec), allocatable :: specs(:)
        type(opt_de),   allocatable :: bins(:)
        real,           allocatable :: vecs(:,:), costs(:)
        real    :: limits(4,2), start(4), half_range, cost
        integer :: counts(size(parms)), i, n, ndim, ntot, nscored
        n          = size(parms)
        ndim       = merge(4, 3, self%parms%l_fit_phshift)
        half_range = 2.*max(self%astigtol, self%df_step)
        allocate(specs(n), bins(n))
        do i = 1,n
            limits(1,:) = [max(self%df_lims(1),parms(i)%dfx - half_range), min(self%df_lims(2),parms(i)%dfx + half_range)]
            limits(2,:) = [max(self%df_lims(1),parms(i)%dfy - half_range), min(self%df_lims(2),parms(i)%dfy + half_range)]
            limits(3,:) = [0., 180.] ! degrees
            limits(4,:) = self%phshift_lims ! radians
            call specs(i)%specify('de', ndim, limits=limits(:ndim,:), maxits=EVOL_MAXTRIALS, ftol=TOL, nblock=EVOL_BLOCK, &
                &draw_key=rnd_draw_key(self%draw_scope, 0, RND_FAM_EVOLUTION, reference=i))
            start      = [parms(i)%dfx, parms(i)%dfy, parms(i)%angast, parms(i)%phshift]
            specs(i)%x = start(:ndim)
            call bins(i)%new(specs(i))
            call bins(i)%begin(specs(i))
        end do
        ntot = n * max(specs(1)%npop, specs(1)%nblock)
        allocate(vecs(ndim,ntot), costs(ntot))
        do
            ntot = 0
            do i = 1,n
                counts(i) = bins(i)%advance(specs(i), vecs(:,ntot+1:))
                ntot      = ntot + counts(i)
            end do
            if( ntot == 0 ) exit
            call ctf_abs_costs(self%parms, self%astigtol, self%parms%phshift, vecs(:,:ntot), self%sq_msk, self%ang_msk, &
                &self%rows(:,0), costs(:ntot), nscored)
            self%de_scores = self%de_scores + nscored
            self%de_rounds = self%de_rounds + 1
            ntot = 0
            do i = 1,n
                if( counts(i) > 0 ) call bins(i)%supply(specs(i), costs(ntot+1:ntot+counts(i)))
                ntot = ntot + counts(i)
            end do
        end do
        do i = 1,n
            call bins(i)%get_best(start(:ndim), cost)
            parms(i)%dfx    = start(1)
            parms(i)%dfy    = start(2)
            parms(i)%angast = start(3)
            if( ndim == 4 ) parms(i)%phshift = canonical_phshift(start(4))
            call self%tfun%apply_convention(parms(i)%dfx, parms(i)%dfy, parms(i)%angast)
            if( specs(i)%nevals - specs(i)%npop >= EVOL_MAXTRIALS ) self%de_on_budget = self%de_on_budget + 1
            call bins(i)%kill
            call specs(i)%kill
        end do
    end subroutine evolve

    ! The continuous fits of several rows in lockstep. Fit r adjusts the first ndim of dfx, dfy (microns), angast
    ! (degrees) and phshift (radians) of parms(r), its start, to row irows(r) of the spectra inside limits(:,:,r);
    ! what it does not adjust stays as parms(r) has it. cc(r) is the correlation it ends with. A round scores the
    ! trial point of every fit that is not done; a fit that is done takes no further trial
    subroutine fit_rows( self, ndim, irows, limits, parms, cc )
        class(ctf_estimate_fit), intent(inout) :: self
        integer,                 intent(in)    :: ndim, irows(:)
        real,                    intent(in)    :: limits(:,:,:)
        type(ctfparams),         intent(inout) :: parms(:)
        real,                    intent(out)   :: cc(:)
        type(lm_state),       allocatable :: lm(:)
        type(lm_box_problem), allocatable :: box(:)
        type(lm_options) :: opts
        real(dp)         :: x(ndim,size(irows)), f(size(irows)), g(ndim,size(irows)), curv(ndim,ndim,size(irows))
        logical          :: live(size(irows))
        integer          :: n, r, round
        n = size(irows)
        opts%maxits         = CONT_MAXROUNDS
        opts%predicted_tol  = CONT_FACTR*epsilon(1._dp)
        opts%accepted_tol   = CONT_FACTR*epsilon(1._dp)
        opts%stationary_tol = CONT_PGTOL
        allocate(opts%scale(ndim), source=1._dp)
        allocate(opts%active(ndim), source=.true.)
        allocate(lm(n), box(n))
        do r = 1,n
            allocate(box(r)%x(ndim), box(r)%trial(ndim), box(r)%lower(ndim), box(r)%upper(ndim))
            box(r)%bounded = .true.
            box(r)%lower   = real(limits(1,:,r),dp)
            box(r)%upper   = real(limits(2,:,r),dp)
            box(r)%x(1)    = real(parms(r)%dfx,dp)
            box(r)%x(2)    = real(parms(r)%dfy,dp)
            if( ndim >= 3 )then
                ! the angle in radians
                box(r)%lower(3) = real(deg2rad(limits(1,3,r)),dp)
                box(r)%upper(3) = real(deg2rad(limits(2,3,r)),dp)
                box(r)%x(3)     = real(deg2rad(parms(r)%angast),dp)
            endif
            if( ndim == 4 ) box(r)%x(4) = real(parms(r)%phshift,dp)
            ! a start outside its box is brought to it
            box(r)%x     = min(max(box(r)%x, box(r)%lower), box(r)%upper)
            box(r)%trial = box(r)%x
            x(:,r)       = box(r)%x
        enddo
        ! the terms at the starts
        live = .true.
        call self%rows_terms(ndim, irows, parms, x, live, f, g, curv)
        do r = 1,n
            call lm(r)%begin(opts, f(r), g(:,r), curv(:,:,r))
            live(r) = lm(r)%advance(box(r)) == LM_TRIAL
        enddo
        self%continuous_evals = self%continuous_evals + n
        do round = 1,CONT_MAXROUNDS
            if( .not. any(live) ) exit
            self%cont_rounds      = self%cont_rounds + 1
            self%continuous_evals = self%continuous_evals + count(live)
            do r = 1,n
                if( live(r) ) x(:,r) = box(r)%trial
            enddo
            call self%rows_terms(ndim, irows, parms, x, live, f, g, curv)
            do r = 1,n
                if( .not. live(r) ) cycle
                call lm(r)%supply(box(r), f(r), g(:,r), curv(:,:,r))
                live(r) = lm(r)%advance(box(r)) == LM_TRIAL
            enddo
        enddo
        do r = 1,n
            parms(r)%dfx = real(box(r)%x(1))
            parms(r)%dfy = real(box(r)%x(2))
            if( ndim >= 3 ) parms(r)%angast  = rad2deg(real(box(r)%x(3)))
            if( ndim == 4 ) parms(r)%phshift = canonical_phshift(real(box(r)%x(4)))
            cc(r) = -real(lm(r)%outcome%f)
            if( .not. lm(r)%outcome%converged .and. lm(r)%outcome%niter >= CONT_MAXROUNDS )then
                self%cont_on_bound = self%cont_on_bound + 1
            endif
        enddo
    end subroutine fit_rows

    ! The continuous cost, its gradient and its curvature of every live fit at its point x(:,r). The sums over
    ! the mask run in fixed blocks of pixels, a thread taking whole blocks of whichever fits, and a fit's blocks
    ! are added in their order: the terms are the same for every team
    subroutine rows_terms( self, ndim, irows, parms, x, live, f, g, curv )
        class(ctf_estimate_fit), intent(in)  :: self
        integer,                 intent(in)  :: ndim, irows(:)
        type(ctfparams),         intent(in)  :: parms(:)
        real(dp),                intent(in)  :: x(:,:)
        logical,                 intent(in)  :: live(:)
        real(dp),                intent(out) :: f(:), g(:,:), curv(:,:,:)
        real(dp), allocatable :: block_sq(:,:), block_dot(:,:), block_dcc(:,:,:,:), block_jj(:,:,:,:), block_ja(:,:,:)
        integer :: nblocks, r, iblock, lo, hi
        nblocks = nsum_blocks(self%npix_msk)
        allocate(block_sq(nblocks,size(irows)), block_dot(nblocks,size(irows)), block_dcc(2,4,nblocks,size(irows)), &
            &block_jj(4,4,nblocks,size(irows)), block_ja(4,nblocks,size(irows)))
        !$omp parallel do collapse(2) default(shared) private(r,iblock,lo,hi) schedule(static) proc_bind(close)
        do r = 1,size(irows)
            do iblock = 1,nblocks
                if( .not. live(r) ) cycle
                call sum_block_range(iblock, self%npix_msk, lo, hi)
                call ctf_fit_sums(parms(r), ndim, x(:,r), .true., self%sq_msk(lo:hi), self%ang_msk(lo:hi), &
                    &self%rows(lo:hi,irows(r)), block_sq(iblock,r), block_dot(iblock,r), block_dcc(:,:,iblock,r), &
                    &block_jj(:,:,iblock,r), block_ja(:,iblock,r))
            end do
        end do
        !$omp end parallel do
        do r = 1,size(irows)
            if( .not. live(r) ) cycle
            call ctf_fit_terms(parms(r), self%astigtol, ndim, x(:,r), self%npix_msk, sum(block_sq(:,r)), sum(block_dot(:,r)), &
                &sum(block_dcc(:,:,:,r), dim=3), sum(block_jj(:,:,:,r), dim=3), sum(block_ja(:,:,r), dim=2), &
                &f(r), g(:,r), curv(:,:,r))
        end do
    end subroutine rows_terms

    ! subtracts from a spectrum (an array with the origin at its centre pixel) its mean over a box around every
    ! pixel, and zeroes the disc below the high-pass limit
    subroutine subtr_backgr( self, spec )
        class(ctf_estimate_fit), intent(in)    :: self
        real,                    intent(inout) :: spec(:,:)
        real(dp), allocatable :: sat(:,:)
        real(dp) :: backgr, boxsum, rowsum
        real     :: hp_rad
        integer  :: conv_box,hconv_box,cenbox,hp_radsq
        integer  :: i,j,l,r,d,u,npix
        integer  :: lo(self%box),hi(self%box),width(self%box),distsq(self%box)
        hp_rad   = real(self%box)*self%smpd/self%hp
        hp_radsq = floor(hp_rad*hp_rad)
        conv_box = nint(hp_rad*sqrt(2.))
        if(is_even(conv_box)) conv_box = conv_box + 1
        hconv_box = (conv_box-1)/2
        cenbox    = self%box/2+1 ! is the pixel address of central spot
        do i=1,self%box
            lo(i)     = max(1,i-hconv_box)
            hi(i)     = min(self%box,i+hconv_box)
            width(i)  = hi(i)-lo(i)+1
            distsq(i) = (i-cenbox)**2
        enddo
        ! Build a summed-area table
        allocate(sat(0:self%box,0:self%box),source=0._dp)
        do j = 1,self%box
            rowsum = 0._dp
            do i = 1,self%box
                rowsum   = rowsum + real(spec(i,j),dp)
                sat(i,j) = rowsum
            enddo
        enddo
        do j = 1,self%box
            do i = 1,self%box
                sat(i,j) = sat(i,j) + sat(i,j-1)
            enddo
        enddo
        ! subtract in place
        do j = 1,self%box
            d = lo(j)
            u = hi(j)
            do i = 1,self%box
                if( distsq(i)+distsq(j) <= hp_radsq )then
                    spec(i,j) = 0.
                else
                    l      = lo(i)
                    r      = hi(i)
                    npix   = width(i)*width(j)
                    boxsum = sat(r,u)-sat(l-1,u)-sat(r,d-1)+sat(l-1,d-1)
                    backgr = boxsum/real(npix,dp)
                    spec(i,j) = spec(i,j)-real(backgr)
                endif
            enddo
        enddo
        deallocate(sat)
    end subroutine subtr_backgr

    ! is for making a |CTF| spectrum image
    subroutine ctf2pspecimg( self, img, dfx, dfy, angast, phshift )
        class(ctf_estimate_fit), intent(inout) :: self
        class(image),            intent(inout) :: img     ! image (output)
        real,                    intent(in)    :: dfx     ! defocus x-axis
        real,                    intent(in)    :: dfy     ! defocus y-axis
        real,                    intent(in)    :: angast  ! angle of astigmatism
        real,                    intent(in)    :: phshift ! additive phase shift (radians)
        real    :: ang, tval, spaFreqSq, hinv, kinv, inv_ldim(3), canonical_phase
        integer :: lims(3,2),h,mh,k,mk,ldim(3), i,j
        ! initialize
        call self%tfun%init(dfx, dfy, angast)
        call img%zero_and_unflag_ft
        lims     = img%loop_lims(3)
        mh       = abs(lims(1,1))
        mk       = abs(lims(2,1))
        ldim     = img%get_ldim()
        inv_ldim = 1./real(ldim)
        canonical_phase = canonical_phshift(phshift)
        !$omp parallel do collapse(2) default(shared) private(h,hinv,k,kinv,i,j,spaFreqSq,ang,tval) &
        !$omp schedule(static) proc_bind(close)
        do h=lims(1,1),lims(1,2)
            do k=lims(2,1),lims(2,2)
                i         = min(max(1,h+mh+1),ldim(1))
                j         = min(max(1,k+mk+1),ldim(2))
                hinv      = real(h) * inv_ldim(1)
                kinv      = real(k) * inv_ldim(2)
                spaFreqSq = hinv * hinv + kinv * kinv
                ang       = atan2(real(k),real(h))
                tval      = self%tfun%eval_canonical(spaFreqSq, ang, canonical_phase)
                tval      = min(1.,max(tval * tval,SMALL))
                call img%set([i,j,1],sqrt(tval))
            end do
        end do
        !$omp end parallel do
    end subroutine ctf2pspecimg

    ! as per CTFFIND4.1.x
    subroutine calc_ctfres( self, ctfresthreshold )
        class(ctf_estimate_fit), intent(inout) :: self
        real,                    intent(in)    :: ctfresthreshold
        real,    parameter   :: target_smpd     = 1.40 ! Angs
        real,    parameter   :: min_angdist     = 10.  ! degrees
        integer, parameter   :: cross_halfwidth = 10   ! pixels
        real,    pointer     :: ppspec(:,:,:)
        real,    allocatable :: spec1d(:),spec1d_fit(:),spec1d_rank(:),ctf1d(:),nextrema1d(:),frc(:)
        integer, allocatable :: nvals1d(:)
        type(ctf)   :: tfun
        type(image) :: pspec_clip, pspec
        real        :: ave, sdev, start, end, end_rad,start_rad,phshift, smpd_sc, hp_rad, lp_rad
        real        :: mid_angast,mid_angast_rad, angdist_axes, spaFreq,spaFreqSq, scale
        integer     :: ish,sh,n,nshells,cenbox,box_sc
        phshift = self%parms%phshift
        if( self%parms%l_fit_phshift ) phshift = modulo(phshift, PI)
        pspec   = self%pspec4ctfres
        call pspec%get_rmat_ptr(ppspec)
        ! resampling, it is assumed the central spot has already been dealt with
        scale   = 1.0
        box_sc  = self%box
        smpd_sc = self%smpd
        if( self%smpd < target_smpd )then
            scale  = self%smpd / target_smpd
            box_sc = round2even(scale * real(self%box))
            if( box_sc < self%box )then
                ! upsample
                scale   = real(box_sc) / real(self%box)
                smpd_sc = self%smpd / scale
                call pspec_clip%new([box_sc,box_sc,1],self%smpd)
                call pspec%clip(pspec_clip)
                call pspec_clip%zero_edgeavg
                call pspec_clip%fft
                call pspec_clip%pad(pspec)
                call pspec%ifft
                call pspec_clip%kill
            else
                scale  = 1.0
                box_sc = self%box
            endif
        endif
        cenbox   = self%box/2+1
        call pspec%set_smpd(smpd_sc)
        hp_rad = real(self%box)/scale * self%smpd/self%hp 
        lp_rad = real(self%box)/scale * self%smpd/self%lp
        if( DEBUG_HERE )then
            call pspec%write(string('pspec_resampled.mrc'))
            print *,'hp_rad   ', hp_rad
            print *,'lp_rad   ', lp_rad
        endif
        tfun = ctf(self%smpd, self%parms%kV, self%parms%Cs, self%parms%fraca)
        call tfun%init(self%parms%dfx, self%parms%dfy, self%parms%angast)
        ! Spectrum normalization
        start     = sqrt(tfun%SpaFreqSqAtNthZero(3, phshift, deg2rad(self%parms%angast)))
        end       = sqrt(tfun%SpaFreqSqAtNthZero(4, phshift, deg2rad(self%parms%angast)))
        start_rad = start*real(self%box)/scale
        end_rad   = end  *real(self%box)/scale
        if(  start_rad < hp_rad .or. start_rad > lp_rad .or.&
            &end_rad   < hp_rad .or. end_rad   < lp_rad )then
            end_rad   = lp_rad
            start_rad = max(0.5*end_rad, hp_rad)
        endif
        if( DEBUG_HERE )then
            print *,'start     ',start
            print *,'end       ',end
            print *,'start_rad ',start_rad
            print *,'end_rad   ',end_rad
        endif
        if( end_rad-start_rad > 2. )then
            call calc_pspec_stats(start_rad,end_rad, ave, sdev)
            call mask_central_disc(hp_rad, ave)
            where( ppspec > ave+4.*sdev ) ppspec = ave+4.*sdev
            where( ppspec < ave-4.*sdev ) ppspec = ave-4.*sdev
            call calc_pspec_stats(start_rad,end_rad, ave, sdev)
            call pspec%subtr(ave)
            if( sdev < TINY )sdev = 1.
            call pspec%mul(1./sdev)
            call pspec%add(ave)
            if( DEBUG_HERE ) call pspec%write(string('pspec_prepped.mrc'))
        endif
        ! builds 1D/2D profiles
        nshells = floor(sqrt(2.)*real(self%box/2))
        allocate(spec1d(0:nshells),spec1d_fit(0:nshells),frc(0:nshells),&
            &spec1d_rank(0:nshells),ctf1d(0:nshells),nextrema1d(0:nshells), source=0.)
        allocate(nvals1d(0:nshells),source=0)
        ! midway astigmatism & ensuring it has not been zeroed by central cross dampening
        mid_angast   = self%parms%angast + 45.
        angdist_axes = mod(mid_angast, 90.)
        if( abs(angdist_axes) <     min_angdist ) mid_angast = sign(min_angdist ,angdist_axes)
        if( abs(angdist_axes) > 90.-min_angdist ) mid_angast = sign(90.-min_angdist, angdist_axes)
        mid_angast_rad = deg2rad(mid_angast) !- PIO2
        if( DEBUG_HERE ) print *,'mid_angast_rad ', mid_angast_rad
        ! theoretical 1D spectrum & number of extrema
        do sh = 0,nshells
            spaFreq        = scale * real(sh) / real(self%box)
            spaFreqSq      = spaFreq*spaFreq
            ctf1d(sh)      = -tfun%eval_canonical(spaFreqSq, mid_angast_rad, phshift)
            nextrema1d(sh) = real(tfun%nextrema(spaFreqSq, mid_angast_rad, phshift))
        enddo
        ! CTF & calculate #of astigmatism extrema & 1D spectra
        call self%shell_average(tfun, phshift, scale**2, ctf1d, nextrema1d, ppspec(:self%box,:self%box,1), spec1d, nvals1d)
        ! more 1D spectra
        spec1d_fit  = abs(ctf1d)
        spec1d_rank = spec1d
        ! 1D spectrum ranking
        call rank_spec
        if( DEBUG_HERE )then
            glob_count = glob_count + 1
            call self%plot_ctf(string(int2str(glob_count)//'_ctf_rank.eps'), nshells, abs(ctf1d), spec1d, spec1d_rank, smpd_sc)
        endif
        ! FRC
        call calc_frc
        sh = max(1, ctfres_shell())
        self%ctfres = max(2.0*smpd_sc,min(smpd_sc*real(self%box)/real(sh), self%hp))
        if( self%ctfres > self%hp-0.001 ) self%ctfres = ctfresthreshold
        if( DEBUG_HERE )then
            print *,'self%ctfres ',glob_count, self%ctfres, sh
            call self%plot_ctf(string(int2str(glob_count)//'_ctf.eps'), nshells, abs(ctf1d), spec1d_rank, frc, smpd_sc)
        endif
        self%pspec4ctfres = pspec
        ! cleanup
        call pspec%kill
    contains

        integer function ctfres_shell()
            real, parameter :: low_threshold          = 0.1
            real, parameter :: significance_threshold = 0.5
            integer :: h, n_abovelow, n_abovesig, hstart
            logical :: found
            found        = .false.
            n_abovelow   = 0
            n_abovesig   = 0
            ctfres_shell = -1
            hstart = nint(0.1 * real(nshells)) ! ctffind 4.1.14
            do h = hstart,nshells
                found = ((n_abovelow>3)  .and. (frc(h)<low_threshold))&
                        &.or.((n_abovesig>3) .and. (frc(h)<significance_threshold))&
                        &.or.(count(frc(h-4:h) < significance_threshold) > 3) ! custom & more stringent
                if( found )then
                    ctfres_shell = h
                    exit
                endif
                if( frc(h) > low_threshold )          n_abovelow  = n_abovelow+1
                if( frc(h) > significance_threshold ) n_abovesig  = n_abovesig+1
            enddo
            ! signal all the way
            if( n_abovesig == nshells-hstart+1 ) ctfres_shell = nshells
            ! no signal
            if( n_abovesig == 0 ) ctfres_shell = 1
            ! bounds
            ctfres_shell = max(0,min(ctfres_shell,nshells))
        end function ctfres_shell

        subroutine calc_frc
            integer :: winhalfwidth(0:nshells)
            real    :: spec_avg,spec_sdev,fit_avg,fit_sdev,product
            integer :: nh,h,sh,sh_prev,lefth,righth,min_winhalfwidth,hp_ind
            winhalfwidth = 0
            hp_ind       = ceiling(hp_rad)
            ! FRC window sizes
            min_winhalfwidth = nint(real(nshells)/40.0/sqrt(2.))
            sh_prev = 0
            do sh = 1,nshells
                if( .not.is_equal(nextrema1d(sh),nextrema1d(sh-1)) )then
                    do ish = sh_prev,sh-1
                        winhalfwidth(ish) = nint((1.+0.1*real(nextrema1d(sh)))) * (sh-sh_prev+1)
                        winhalfwidth(ish) = max(winhalfwidth(ish), min_winhalfwidth)
                        winhalfwidth(ish) = min(winhalfwidth(ish), nint(real(nshells)/2)-1)
                    enddo
                    sh_prev = sh
                endif
            enddo
            winhalfwidth(0) = winhalfwidth(1)
            winhalfwidth(sh_prev:nshells) = winhalfwidth(sh_prev-1)
            ! FRC
            frc(:) = 1.
            do h = hp_ind,nshells
                spec_avg  = 0.
                spec_sdev = 0.
                fit_avg   = 0.
                fit_sdev  = 0.
                lefth  = h-winhalfwidth(h)
                righth = h+winhalfwidth(h)
                if( lefth < hp_ind )then
                    lefth  = hp_ind
                    righth = lefth + 2*winhalfwidth(h)+1
                endif
                if( righth > nshells )then
                    righth = nshells
                    lefth  = righth - 2*winhalfwidth(h)-1
                endif
                nh        = righth-lefth+1
                spec_avg  = sum(spec1d_rank(lefth:righth))/ real(nh)
                fit_avg   = sum(spec1d_fit(lefth:righth)) / real(nh)
                product   = dot_product(spec1d_rank(lefth:righth)-spec_avg, spec1d_fit(lefth:righth)-fit_avg) / real(nh)
                spec_sdev = sum((spec1d_rank(lefth:righth)-spec_avg)**2.)
                fit_sdev  = sum((spec1d_fit(lefth:righth) -fit_avg )**2.)
                if( spec_sdev>TINY .and. fit_sdev>TINY )then
                    spec_sdev = sqrt(spec_sdev/real(nh))
                    fit_sdev  = sqrt(fit_sdev /real(nh))
                    frc(h)    = product / (spec_sdev*fit_sdev)
                else
                    frc(h) = 0.
                endif
            enddo
        end subroutine

        subroutine rank_spec
            real    :: vec(0:nshells), rankvec(0:nshells), rmin, rmax, areal,  n_extr_diff
            integer :: inds(0:nshells), sh, sh_prev, h, sh_zero, ind, firstsh
            vec     = 0.
            rankvec = 0.
            inds    = 0
            sh_prev = 0
            sh      = 0
            firstsh = nshells
            do h=1,nshells
                n_extr_diff = nextrema1d(h)-nextrema1d(h-1)
                if( (n_extr_diff < 0.9) .or. (n_extr_diff > 1.9) ) cycle
                sh = h-1 ! extremum at h-1
                if( sh_prev > 0 )then
                    if( nextrema1d(h) < 7. )then
                        ! identify zero
                        sh_zero = sh_prev + nint(real(sh-sh_prev)/2.)
                        do ish = sh_prev,sh-1
                            if( (spec1d_fit(ish)<spec1d_fit(ish-1)) .and. (spec1d_fit(ish)<spec1d_fit(ish+1)) ) sh_zero = ish
                        enddo
                        ! downslope ranking
                        n   = sh_zero-sh_prev+1
                        vec = -huge(areal)
                        inds = 0
                        inds(sh_prev:sh_zero) = (/(ish,ish=sh_prev,sh_zero)/)
                        vec(sh_prev:sh_zero)  = spec1d_rank(sh_prev:sh_zero)
                        rankvec(nshells-n+1:nshells) = sin(PIO2*(/(real(ish)/real(n-1),ish=0,n-1)/))
                        call hpsort(vec,inds)
                        do ind = nshells,nshells-n+1,-1
                            ish              = inds(ind)
                            spec1d_rank(ish) = rankvec(ind)
                            firstsh          = min(firstsh,ish)
                        enddo
                        ! upslope ranking
                        n    = sh-sh_zero-1
                        vec  = -huge(areal)
                        inds = 0
                        inds(sh_zero+1:sh-1) = (/(ish,ish=sh_zero+1,sh-1)/)
                        vec(sh_zero+1:sh-1)  = spec1d_rank(sh_zero+1:sh-1)
                        rankvec(nshells-n+1:nshells) = sin(PIO2*(/(real(ish)/real(n),ish=0,n-1)/))
                        call hpsort(vec,inds)
                        do ind = nshells,nshells-n+1,-1
                            ish              = inds(ind)
                            spec1d_rank(ish) = rankvec(ind)
                            firstsh          = min(firstsh,ish)
                        enddo
                    else
                        rmin = minval(spec1d_rank(sh_prev:sh-1))
                        rmax = maxval(spec1d_rank(sh_prev:sh-1))
                        spec1d_rank(sh_prev:sh-1) = spec1d_rank(sh_prev:sh-1) - rmin
                        if( rmax-rmin > 1.e-4 )then
                            spec1d_rank(sh_prev:sh-1) = spec1d_rank(sh_prev:sh-1) / (rmax-rmin)
                        endif
                        firstsh = min(firstsh,sh_prev)
                        firstsh = min(firstsh,sh-1)
                    endif
                endif
                sh_prev = sh
            enddo
            if( firstsh >= 0 ) spec1d_rank(:firstsh) = 1.0
        end subroutine rank_spec

        subroutine mask_central_disc( radius, val )
            real, intent(in) :: radius, val
            real    :: shsq, radiussq
            integer :: i,j,h,k
            radiussq = real(ceiling(radius)**2)
            do j = 1,self%box
                k = pix2logical(j)
                do i = 1,self%box
                    h = pix2logical(i)
                    shsq = real(h*h+k*k)
                    if( shsq < radiussq ) ppspec(i,j,1) = val
                enddo
            enddo
        end subroutine mask_central_disc

        subroutine calc_pspec_stats( minsh, maxsh, ave, sdev)
            real, intent(in)  :: minsh, maxsh
            real, intent(out) :: ave, sdev
            real    :: hsq,shsq,v,sumsq,sum,minshsq,maxshsq,cross_halfwidthsq,ksq
            integer :: i,j,h,k,n
            minshsq = minsh*minsh
            maxshsq = maxsh*maxsh
            cross_halfwidthsq = cross_halfwidth**2
            n     = 0
            sum   = 0.
            sumsq = 0.
            do j = 1,self%box
                k   = pix2logical(j)
                ksq = real(k*k)
                if( ksq <= cross_halfwidthsq ) cycle
                if( ksq >= maxshsq )           cycle
                do i = 1,self%box
                    h   = pix2logical(i)
                    hsq = real(h*h)
                    if( hsq <= cross_halfwidthsq ) cycle
                    shsq = hsq+ksq
                    if( shsq >= maxshsq ) cycle
                    if( shsq <= minshsq ) cycle
                    v = ppspec(i,j,1)
                    sum   = sum+ v
                    sumsq = sumsq + v*v
                    n = n + 1
                enddo
            enddo
            ave  = sum / real(n)
            sdev = sqrt(sumsq/real(n) - ave*ave)
        end subroutine calc_pspec_stats

        elemental integer function pix2logical( i )
            integer, intent(in) :: i
            pix2logical = i-cenbox
        end function pix2logical

    end subroutine calc_ctfres

    ! The spectrum's average over each shell of the astigmatic model (ctf1d and nextrema1d along the model's
    ! mid axis). A row is summed into its shells by one thread, in its pixels' order, and the rows are added
    ! after the region in theirs, in double: the average is the same for every team.
    subroutine shell_average( self, tfun, phshift, sc_correction, ctf1d, nextrema1d, spec, spec1d, nvals1d )
        class(ctf_estimate_fit), intent(in)  :: self
        type(ctf),               intent(in)  :: tfun
        real,                    intent(in)  :: phshift, sc_correction, ctf1d(0:), nextrema1d(0:)
        real,                    intent(in)  :: spec(self%box,self%box)
        real,                    intent(out) :: spec1d(0:)
        integer,                 intent(out) :: nvals1d(0:)
        real,    allocatable :: row_sums(:,:)
        integer, allocatable :: row_counts(:,:)
        integer :: j
        allocate(row_sums(0:ubound(ctf1d,1),self%box), row_counts(0:ubound(ctf1d,1),self%box))
        !$omp parallel do default(shared) private(j) schedule(static) proc_bind(close)
        do j=1,self%box
            call self%shell_row(tfun, phshift, sc_correction, ctf1d, nextrema1d, spec, j, row_sums(:,j), row_counts(:,j))
        enddo
        !$omp end parallel do
        nvals1d = sum(row_counts, dim=2)
        spec1d  = real(sum(real(row_sums,dp), dim=2))
        where( nvals1d > 0 ) spec1d = spec1d / real(nvals1d)
    end subroutine shell_average

    ! Row j of the spectrum summed into the model's shells: a pixel belongs to the shell whose number of
    ! extrema, then whose transfer function, is nearest to the astigmatic model's at the pixel.
    subroutine shell_row( self, tfun, phshift, sc_correction, ctf1d, nextrema1d, spec, j, row_sum, row_count )
        class(ctf_estimate_fit), intent(in)  :: self
        type(ctf),               intent(in)  :: tfun
        real,                    intent(in)  :: phshift, sc_correction, ctf1d(0:), nextrema1d(0:)
        real,                    intent(in)  :: spec(self%box,self%box)
        integer,                 intent(in)  :: j
        real,                    intent(out) :: row_sum(0:)
        integer,                 intent(out) :: row_count(0:)
        real    :: ang, spaFreqSq, ctf2d, nextr
        integer :: i,sh,h,k,nshells
        nshells   = ubound(ctf1d,1)
        row_sum   = 0.
        row_count = 0
        k = j - (self%box/2+1)
        do i=1,self%box
            h         = i - (self%box/2+1)
            ang       = ft_map_astigang(h,k)
            spaFreqSq = sc_correction * ft_map_spafreqsq(h,k)
            nextr     = real(tfun%nextrema(spaFreqSq, ang, phshift))
            ctf2d     = -tfun%eval_canonical(spaFreqSq, ang, phshift)
            sh        = get_shell(ctf2d, nextr)
            ! a pixel without a shell is left out
            if( sh < 0 .or. sh > nshells ) cycle
            row_count(sh) = row_count(sh) + 1
            row_sum(sh)   = row_sum(sh)   + spec(i,j)
        enddo

      contains

        integer function get_shell(ctf2d, extremum2d)
            real, intent(in) :: ctf2d, extremum2d
            real    :: diff, diff_prev, diff_next, ctf_diff, ctf_diff_saved
            integer :: ih
            get_shell = -1
            ctf_diff  = huge(ctf_diff)
            do ih=0,nshells
                diff = abs(extremum2d-real(nextrema1d(ih)))
                if( ih == 0 )then
                    diff_prev = huge(diff_prev)
                else
                    diff_prev = abs(extremum2d-nextrema1d(ih-1))
                endif
                if( ih == nshells )then
                    diff_next = huge(diff_next)
                else
                    diff_next = abs(extremum2d-nextrema1d(ih+1))
                endif
                if( extremum2d > nextrema1d(nshells) )then
                    get_shell = nshells
                else
                    if( (diff <= 0.01) .or.((diff < diff_prev).and.(diff <= diff_next).and.&
                        &(.not.is_equal(nextrema1d(max(0,ih-1)),nextrema1d(min(ih+1,nshells))))) )then
                        ctf_diff_saved = ctf_diff
                        ctf_diff       = abs(ctf2d-ctf1d(ih))
                        if( ctf_diff < ctf_diff_saved ) get_shell = ih
                    endif
                endif
            enddo
            if( get_shell < 0 )THROW_WARN('no shell found')
        end function get_shell

    end subroutine shell_row

    ! Calculate ice fraction score
    ! self%freslims1d, self%roavg_spec1d, self%resmsk1D are modified on output
    subroutine calc_icefrac( self )
        class(ctf_estimate_fit), intent(inout) :: self
        real, allocatable :: res(:)
        type(ctf) :: tfun
        real      :: phshift, start_freq, end_freq, mean_ice_band1, mean_ctf_peak1
        integer   :: cnt, start_find, end_find, ctf_max, ice_max
        if( 2.*self%smpd > ICE_BAND1 )then
            ! no ice to be detected
            self%icefrac = 0.
            return
        endif
        if( self%parms%l_fit_phshift )then
            ! is uninformative with phase shift
            self%icefrac = 0.
            return
        endif
        ! init
        phshift = self%parms%phshift
        tfun    = ctf(self%smpd, self%parms%kV, self%parms%Cs, self%parms%fraca)
        res     = get_resarr( self%box, self%smpd )
        call tfun%init(self%parms%dfx, self%parms%dfy, self%parms%angast)
        ! recalculate 1d power spectrum to nyquist
        self%freslims1d(2) = self%pspec%get_nyq()
        if(allocated(self%roavg_spec1d)) deallocate(self%roavg_spec1d)
        if(allocated(self%resmsk1D)) deallocate(self%resmsk1D)
        allocate(self%roavg_spec1d(self%flims1d(1):self%flims1d(2)),source=0.)
        allocate(self%resmsk1D(self%flims1d(1):self%flims1d(2)), source=.false.)
        do cnt = self%freslims1d(1),self%freslims1d(2)
            self%resmsk1D(cnt) = .true.
        enddo
        call self%gen_roavspec1d(.false.)
        ! find index of pspec max amplitude between 1st and second zero
        start_freq = sqrt(tfun%SpaFreqSqAtNthZero(1,phshift,deg2rad(self%parms%angast)))
        end_freq   = sqrt(tfun%SpaFreqSqAtNthZero(2,phshift,deg2rad(self%parms%angast)))
        start_find = nint(start_freq * real(self%box))
        end_find   = nint(end_freq   * real(self%box))
        ctf_max    = maxloc(self%roavg_spec1d(start_find:end_find),DIM=1) + start_find - 1
        ! find index of pspec max amplitude at ideal ice peak location += 10 frequencies
        ice_max    = get_find_at_res(res, ICE_BAND1)
        start_find = max(1,          ice_max - 10)
        end_find   = min(self%box/2, ice_max + 10)
        ice_max    = maxloc(self%roavg_spec1d(start_find:end_find),DIM=1) + start_find - 1
        ! mean peaks +- 1 frequency (so long as positive to account for very sharp peaks)
        mean_ctf_peak1 = mean_positive_amps(ctf_max, 1)
        mean_ice_band1 = mean_positive_amps(ice_max, 1)
        ! adjust ice mean if thon rings in ice band. Assume damping of 1st peak / 2.
        if( self%ctfres < 3.8 .and. mean_ice_band1 > (mean_ctf_peak1 / 2) ) mean_ice_band1 = mean_ice_band1 - (mean_ctf_peak1 / 2)
        self%icefrac = mean_ice_band1 / mean_ctf_peak1
        if(isnan(self%icefrac)) self%icefrac = 10.0 ! Made high as likely an issue with micrograph
        ! clean up
        if(allocated(res)) deallocate(res)

    contains
        
        real function mean_positive_amps(peak, width)
            integer, intent(in) :: peak, width
            integer :: cnt, n
            real    :: peaksum
            peaksum = 0.
            n = 0
            do cnt = peak - width, min(self%flims1d(2),peak + width)
                if(self%roavg_spec1d(cnt) > 0.) then
                    peaksum = peaksum + self%roavg_spec1d(cnt)
                    n = n + 1
                end if
            end do
            mean_positive_amps = peaksum / n
        end function mean_positive_amps
        
    end subroutine calc_icefrac
    
    ! fit dfx/y to 2 polynomials
    subroutine fit_polynomial( self )
        class(ctf_estimate_fit), intent(inout) :: self
        real(dp) :: x(2,self%ntotpatch), yx(self%ntotpatch), yy(self%ntotpatch), sig(self%ntotpatch)
        real(dp) :: v(POLYDIM,POLYDIM), w(POLYDIM), chi_sq
        integer  :: pi,pj, cnt
        cnt = 0
        do pi=1,self%npatches(1)
            do pj = 1,self%npatches(2)
                cnt = cnt + 1
                call self%pix2poly(real(self%centers(pi,pj,1),dp),real(self%centers(pi,pj,2),dp),&
                    &x(1,cnt),x(2,cnt))
                yx(cnt) = real(self%parms_patch(pi,pj)%dfx,dp)
                yy(cnt) = real(self%parms_patch(pi,pj)%dfy,dp)
            enddo
        enddo
        sig = 1.d0
        call svd_multifit(x,yx,sig,self%polyx,v,w,chi_sq,poly)
        call svd_multifit(x,yy,sig,self%polyy,v,w,chi_sq,poly)
    end subroutine fit_polynomial

    function poly(p,n) result( res )
        real(dp), intent(in) :: p(:)
        integer,  intent(in) :: n
        real(dp) :: res(n), x,y
        x = p(1)
        y = p(2)
        res = [1.d0, x, x*x, x*x*x, y, y*y, y*y*y, x*y, x*y*y, x*x*y]
    end function poly

    ! real space coordinates to polynomial coordinates
    subroutine pix2poly( self, xin, yin, xout, yout )
        class(ctf_estimate_fit), intent(inout) :: self
        real(dp),                intent(in)    :: xin,yin
        real(dp),                intent(out)   :: xout,yout
        xout = (xin-1.d0) / real(self%ldim_mic(1)-1,dp) - 0.5d0
        yout = (yin-1.d0) / real(self%ldim_mic(2)-1,dp) - 0.5d0
    end subroutine pix2poly

    ! evaluate fitted defocus
    subroutine pix2polyvals( self, xin, yin, dfx, dfy )
        class(ctf_estimate_fit), intent(inout) :: self
        real,                    intent(in)    :: xin,yin
        real,                    intent(out)   :: dfx,dfy
        real(dp) :: xp,yp
        call self%pix2poly(real(xin,dp),real(yin,dp), xp,yp)
        dfx = real(poly2val(self%polyx,xp,yp))
        dfy = real(poly2val(self%polyy,xp,yp))

    contains

        real(dp) function poly2val(p,x,y)
            real(dp), intent(in) :: p(POLYDIM),x,y
            poly2val = dot_product(p, [1.d0, x, x*x, x*x*x, y, y*y, y*y*y, x*y, x*y*y, x*x*y])
        end function poly2val

    end subroutine pix2polyvals

    subroutine plot_ctf( self, fname, n, ctf_th, ctf_fit, frc, smpd )
        class(ctf_estimate_fit), intent(inout) :: self
        class(string),           intent(in)    :: fname
        integer,                 intent(in)    :: n
        real,                    intent(in)    :: ctf_th(n), ctf_fit(n), frc(n), smpd
        type(string)          :: title
        type(CPlot2D_type)    :: plot2D
        type(CDataSet_type)   :: dataset1, dataset2, dataset3
        type(CDataPoint_type) :: point
        real                  :: f,g
        integer               :: i
        call CPlot2D__new(plot2D, fname%to_char())
        call CPlot2D__SetXAxisSize(plot2D, 320._c_double)
        call CPlot2D__SetYAxisSize(plot2D, 240._c_double)
        call CPlot2D__SetDrawLegend(plot2D, C_FALSE)
        ! plot
        call CDataSet__new(dataSet1)
        call CDataSet__new(dataSet2)
        call CDataSet__new(dataSet3)
        call CDataSet__SetDrawMarker(dataSet1, C_FALSE)
        call CDataSet__SetDrawMarker(dataSet2, C_FALSE)
        call CDataSet__SetDrawMarker(dataSet3, C_FALSE)
        call CDataSet__SetDatasetColor(dataSet1, 0.0_c_double, 0.0_c_double, 1.0_c_double)
        call CDataSet__SetDatasetColor(dataSet2, 1.0_c_double, 0.0_c_double, 0.0_c_double)
        call CDataSet__SetDatasetColor(dataSet3, 0.0_c_double, 1.0_c_double, 0.0_c_double)
        do i = 1, n
            if( i == 1 )then
                g = 0.0
            else
                f = smpd * real(self%box) / real(i-1)
                g = 1.0/f
            endif
            call CDataPoint__new2( real(g, c_double), real(frc(i), c_double), point)
            call CDataSet__AddDataPoint(dataSet1, point)
            call CDataPoint__delete(point)
            call CDataPoint__new2( real(g, c_double), real(ctf_th(i), c_double), point)
            call CDataSet__AddDataPoint(dataSet2, point)
            call CDataPoint__delete(point)
            call CDataPoint__new2( real(g, c_double), real(ctf_fit(i), c_double), point)
            call CDataSet__AddDataPoint(dataSet3, point)
            call CDataPoint__delete(point)
        end do
        call CPlot2D__AddDataSet(plot2D, dataset1)
        call CPlot2D__AddDataSet(plot2D, dataset2)
        call CPlot2D__AddDataSet(plot2D, dataset3)
        call CDataSet__delete(dataset1)
        call CDataSet__delete(dataset2)
        call CDataSet__delete(dataset3)
        title = 'Spectral Resolution (1/Ang)'//C_NULL_CHAR
        call CPlot2D__SetXAxisTitle(plot2D, title%to_char())
        call CPlot2D__OutputPostScriptPlot(plot2D, fname%to_char()//c_null_char)
        call CPlot2D__delete(plot2D)
    end subroutine plot_ctf

    subroutine write_doc( self, moviename, fname )
        class(ctf_estimate_fit), intent(inout) :: self
        class(string),           intent(in)    :: moviename, fname
        type(oris) :: os
        real(dp)   :: x,y
        integer    :: i,pi,pj,cnt
        if( DEBUG_HERE )then
            call os%new(3+self%ntotpatch, is_ptcl=.false.)
        else
            call os%new(3, is_ptcl=.false.)
        endif
        call os%set(1,'smpd',    self%parms%smpd)
        call os%set(1,'cs',      self%parms%cs)
        call os%set(1,'kv',      self%parms%kv)
        call os%set(1,'fraca',   self%parms%fraca)
        call os%set_dfx(1,       self%parms%dfx)
        call os%set_dfy(1,       self%parms%dfy)
        call os%set(1,'angast',  self%parms%angast)
        call os%set(1,'phshift', self%parms%phshift)
        call os%set(1,'forctf',  moviename)
        call os%set(1,'xdim',    self%ldim_mic(1))
        call os%set(1,'ydim',    self%ldim_mic(2))
        call os%set(1,'ctfres',  self%ctfres)
        call os%set(1,'icefrac', self%icefrac)
        call os%set(1,'ctfcc',   self%cc_fit)
        call os%set(1,'npatch',  self%ntotpatch)
        if( self%ntotpatch == 0 )then
            self%polyx = 0.
            self%polyy = 0.
            self%polyx(1) = self%parms%dfx
            self%polyy(1) = self%parms%dfy
        endif
        do i = 1, POLYDIM
            call os%set(2,'px'//int2str(i),real(self%polyx(i)))
            call os%set(3,'py'//int2str(i),real(self%polyy(i)))
        enddo
        if( DEBUG_HERE )then
            cnt = 3
            do pi=1,self%npatches(1)
                do pj=1,self%npatches(2)
                    cnt = cnt+1
                    call self%pix2poly(real(self%centers(pi,pj,1),dp), real(self%centers(pi,pj,2),dp), x,y)
                    call os%set(cnt,'x',real(x))
                    call os%set(cnt,'y',real(y))
                    call os%set_dfx(cnt,self%parms_patch(pi,pj)%dfx)
                    call os%set_dfy(cnt,self%parms_patch(pi,pj)%dfy)
                enddo
            enddo
        endif
        call os%write(fname)
        call os%kill
    end subroutine write_doc

    ! DESTRUCTOR

    subroutine bench_counts( self, fnr, prefix )
        class(ctf_estimate_fit), intent(in) :: self
        integer,                 intent(in) :: fnr
        character(len=*),        intent(in) :: prefix
        write(fnr,'(a,i0)') prefix//' grid scores                 : ', self%grid_scores
        write(fnr,'(a,i0)') prefix//' DE scores                   : ', self%de_scores
        write(fnr,'(a,i0)') prefix//' DE rounds                   : ', self%de_rounds
        write(fnr,'(a,i0)') prefix//' DE bins on the budget       : ', self%de_on_budget
        write(fnr,'(a,i0)') prefix//' continuous evaluations      : ', self%continuous_evals
        write(fnr,'(a,i0)') prefix//' continuous rounds           : ', self%cont_rounds
        write(fnr,'(a,i0)') prefix//' continuous fits on the bound: ', self%cont_on_bound
    end subroutine bench_counts

    ! The fit's part of a micrograph's benchmark record; rt_sum is what the written steps add up to
    subroutine bench_timings( self, fnr, prefix, rt_sum )
        class(ctf_estimate_fit), intent(in)  :: self
        integer,                 intent(in)  :: fnr
        character(len=*),        intent(in)  :: prefix
        real(dp),                intent(out) :: rt_sum
        write(fnr,'(a,1x,f0.3)') prefix//' fit setup                   :', self%rt_setup
        write(fnr,'(a,1x,f0.3)') prefix//' tile spectra                :', self%rt_tiles
        write(fnr,'(a,1x,f0.3)') prefix//' mean spectrum               :', self%rt_mean
        write(fnr,'(a,1x,f0.3)') prefix//' spectrum preparation        :', self%rt_prep
        write(fnr,'(a,1x,f0.3)') prefix//' grid search                 :', self%rt_grid
        write(fnr,'(a,1x,f0.3)') prefix//' refinement                  :', self%rt_refine
        write(fnr,'(a,1x,f0.3)') prefix//' resolution estimate         :', self%rt_ctfres
        write(fnr,'(a,1x,f0.3)') prefix//' ice fraction                :', self%rt_ice
        write(fnr,'(a,1x,f0.3)') prefix//' patch refinement            :', self%rt_patch
        rt_sum = self%rt_setup + self%rt_tiles + self%rt_mean + self%rt_prep + self%rt_grid + self%rt_refine + &
            &self%rt_ctfres + self%rt_ice + self%rt_patch
    end subroutine bench_timings

    ! number of patches the micrograph is fitted in
    pure integer function get_npatches( self )
        class(ctf_estimate_fit), intent(in) :: self
        get_npatches = self%ntotpatch
    end function get_npatches

    subroutine kill( self )
        class(ctf_estimate_fit), intent(inout) :: self
        self%cc_fit       = -1.
        self%ctfres       = -1.
        self%icefrac      = -1.
        nullify(self%micrograph)
        call self%pspec%kill
        call self%pspec_ctf%kill
        call self%pspec4ctfres%kill
        if( allocated(self%roavg_spec1d) ) deallocate(self%roavg_spec1d)
        if( allocated(self%cc_msk) )       deallocate(self%cc_msk)
        if( allocated(self%resmsk1D) )     deallocate(self%resmsk1D)
        if( allocated(self%inds_msk) )     deallocate(self%inds_msk)
        if( allocated(self%tiles) )    deallocate(self%tiles,self%tiles_centers)
        if( allocated(self%rows) )     deallocate(self%rows)
        if( allocated(self%sq_msk) )   deallocate(self%sq_msk,self%ang_msk,self%sq1d)
        if( allocated(self%centers) )then
            deallocate(self%centers,self%parms_patch)
            self%ntotpatch = 0
            self%npatches  = 0
        endif
        ! the process-wide Fourier maps are not the fit's: other users (image CTF kernel, class averager) keep them
        self%exists = .false.
    end subroutine kill

end module simple_ctf_estimate_fit
