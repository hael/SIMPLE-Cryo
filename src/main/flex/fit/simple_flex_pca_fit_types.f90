!@descr: flex_pca fit state: the composed per-fit value, its lifecycle, and the distributed payload value
!
! What a probe EM fit IS, as data: identity and resolved policy (spec), the model handles
! (model), the cross-iteration state (history), the E-step bank (estep), the M-step system
! (mstep), diagnostics (diag) and the per-iteration workspace (iter). Each piece frees itself;
! the fit's kill runs the pieces in dependency order. The probe fit (simple_flex_probe_fit) extends
! this type with its iteration procedures; nothing here computes.
module simple_flex_pca_fit_types
use, intrinsic :: iso_fortran_env, only: int64
use simple_core_module_api,        only: dp, fplane_type, simple_exception, string
use simple_flex_gpu_pass,          only: flex_gpu_pass
use simple_image,                  only: image
use simple_rec_samples,            only: rec_samples
use simple_flex_pca_polar,         only: flex_polar_bank
use simple_flex_pca_crossfsc,      only: crossfsc_file
use simple_flex_pca_mstep,         only: flex_fit_mstep
use simple_flex_pca_records,       only: flex_fit_model, flex_selection
implicit none
private
#include "simple_local_flags.inc"

public :: flex_fit_bytes, flex_host_storage
public :: flex_fit, flex_fit_spec, flex_fit_model, flex_fit_history, flex_fit_mstep, flex_fit_diag, flex_fit_iter
public :: flex_probe_part, probe_part_borrow, probe_part_restore, add_probe_fit_fields, PROBE_PART_FAMILY
public :: xfsc_ctx_t
public :: cleanup_plane

! Per-fit EM state, owned by the driver so one loop can advance two resident fits.
! Lifecycle: mix_* and their work arrays (rhs0th, mkth, lwth, rkth, mxa_*) live across
! iterations; only kill_probe_fit or the rank-change resize in fit_iter_begin may free them.
! identity, selection and artifact namespaces
type :: flex_fit_spec
    integer              :: id = 0     ! 1 = fit A, 2 = fit B, 0 = single fit
    type(string)         :: fprefix    ! eigenvolume namespace (default 'flex_pca_pc')
    type(string)         :: meta_fname ! probe-state file (default COV_PROBE_META)
    type(flex_selection) :: sel        ! this fit's half of the master's selection
    integer, allocatable :: ppinds(:)  ! probe-stage subsample; owned per fit (the banked-
    integer              :: npp = 0, npp_global = 0 ! local selection and full fit size for the polar grid
    real(dp)             :: conv_thresh = 0.d0
    logical              :: l_mix_req   = .false.
    integer              :: kmix           = 0, n_mix_warm = 3
    integer              :: kfr_ann(2)     = 0
    real                 :: dstep_ann      = 0., lp_it = 0.
    logical              :: l_deflate_mean = .false.
    integer              :: vdfl           = 0
  contains
    procedure :: kill => flex_fit_spec_kill
end type flex_fit_spec

! cross-iteration state: convergence, the previous basis, and the MCFA mixture with its work arrays and distributed-reduce buffers (freed only here or by the rank-change resize)
type :: flex_fit_history
    real(dp)                 :: nll_prev    = 0.d0
    logical                  :: l_converged = .false.
    type(image), allocatable :: prev_real(:) ! previous iteration's orthonormal basis
    logical                  :: l_mix_active = .false.
    logical                  :: l_mix_used   = .false.
    real(dp)                 :: ldOm_mix     = 0.d0, ldOm_used = 0.d0
    real(dp),    allocatable :: mix_xi(:,:), mix_Om(:,:), mix_Ominv(:,:), mix_pi(:)
    real(dp),    allocatable :: mix_Omxi(:,:), mix_xiOx(:), mix_lpi(:)
    real(dp),    allocatable :: rhs0th(:,:), mkth(:,:,:), lwth(:,:), rkth(:,:)
    real(dp),    allocatable :: mxa_sr(:,:), mxa_sm(:,:,:), mxa_smm(:,:,:,:), mxa_sainv(:,:,:)
    real(dp),    allocatable :: dm_sr(:), dm_sm(:,:), dm_smm(:,:,:), dm_sai(:,:)
  contains
    procedure :: kill => flex_fit_history_kill
end type flex_fit_history

! cross-fit-FSC payloads and ridge, and the per-thread timings
type :: flex_fit_diag
    real(dp), allocatable :: gam_dbg(:,:)
    real(dp), allocatable :: sec_bank_thr(:), sec_ring_thr(:), sec_exact_thr(:), sec_solve_thr(:)
    ! ---- cross-fit-FSC (crossfsc) per-fit hooks; the driver (xfsc_ctx_t) owns every decision ----
    ! fit_iter_finish harvests the writer payloads when l_xf_harvest is set (H from kpk_e/kpk_o) and sets
    ! xf_invtau2 (record t-1, xfsc_prep_iter) as the operator's ridge before the solves, once.
    logical               :: l_xf_harvest = .false.
    real,     allocatable :: xf_h_e(:,:), xf_h_o(:,:) ! (filtsz,ncomp) per-shell H, pre-ridge
    real,     allocatable :: xf_invtau2(:,:)          ! (ncomp,filtsz) ridge from record t-1
  contains
    procedure :: kill => flex_fit_diag_kill
end type flex_fit_diag

! per-iteration workspace: prior, thread scratch, batch rows, Gamma and likelihood accumulators, projection planes
type :: flex_fit_iter
    integer                        :: iteration = 0
    real(dp),          allocatable :: prior(:)
    real(dp),          allocatable :: Gth(:,:,:), Ath(:,:,:), bth(:,:), cth(:,:), zth(:,:)
    real(dp),          allocatable :: Ainvth(:,:,:), Acpth(:,:,:)
    real(dp),          allocatable :: hth(:,:)
    real(dp),          allocatable :: nll_thr(:)
    real(dp),          allocatable :: zbatch(:,:), dens(:,:,:)
    logical,           allocatable :: valid(:), valid_e(:), valid_o(:)
    real(dp),          allocatable :: gam_thr(:,:), gam_acc(:), gam_sum(:)
    integer,           allocatable :: nval_thr(:)
    real(dp)                       :: nll_tot = 0.d0
    integer                        :: nval    = 0
    type(fplane_type), allocatable :: basis_fpls(:,:), mean_fpl(:)
    type(rec_samples), allocatable :: mean_es(:) ! per-thread sample sets of the E-step's projections
  contains
    procedure :: kill => flex_fit_iter_kill
end type flex_fit_iter

! A part's slot in the parts' exchange holds its one or two fits in fit order (add_probe_fit_fields): fit f's fields
! are at PROBE_FIELDS*(f-1) plus the ids below; PF_META holds the iteration, the fit, the rank, the valid rows, the
! rows, the mixture size and the shapes of the packed kernels and right-hand sides
integer, parameter :: PROBE_PART_FAMILY = 4
integer, parameter :: PROBE_FIELDS      = 16
integer, parameter :: PF_META = 1, PF_ROWS = 2, PF_GAMMA = 3, PF_NLL = 4, PF_MIX_SR = 5, PF_MIX_SM = 6, PF_MIX_SMM = 7, &
    &PF_MIX_SAI = 8, PF_WARM = 9, PF_KPK_E = 10, PF_KPK_O = 11, PF_RPK_E = 12, PF_RPK_O = 13
integer, parameter :: PF_NMETA = 10

! One probe iteration's distributed payload: what a worker ships and a master folds. NOT fit
! state: Gamma, the packed pair kernels and right-hand sides and the mixture buffers are BORROWED
! from the fit around the publication and the fold (probe_part_borrow / probe_part_restore, by
! move_alloc, never a copy) so the value describes exactly what a part's slot holds.
type :: flex_probe_part
    integer               :: ncomp          = 0, nval = 0
    real(dp)              :: nll_sum = 0.d0
    real(dp), allocatable :: gam_sum(:)               ! Gamma numerator (summed, divided by the reduced nval)
    real,     allocatable :: kpk_e(:,:), kpk_o(:,:)   ! packed PCG pair kernels
    complex,  allocatable :: rpk_e(:,:), rpk_o(:,:)   ! packed PCG right-hand sides
    real(dp), allocatable :: mix_sr(:), mix_sm(:,:), mix_smm(:,:,:), mix_sainv(:,:) ! MCFA additive statistics
    real(dp), allocatable :: z_warm(:,:)              ! ordered latent rows only during initialisation
    integer,  allocatable :: pinds(:)                 ! global particle ids in fit order
    integer               :: nrows = 0, iteration = 0, fit_id = 0
    logical               :: l_mix_borrowed = .false. ! restore returns the mixture buffers to the fit
  contains
    procedure :: add_fields  => probe_part_add_fields
    procedure :: publish_fit => probe_part_publish_fit
    procedure :: add_fit     => probe_part_add_fit
    procedure :: kill        => probe_part_kill
end type flex_probe_part

! One probe EM fit (the paired engine's per-fit state, composed). The pieces own their
! allocations and free them through their own kill; the fit's kill runs them in dependency order.
! LIFECYCLE CONTRACT (the MCFA free-on-iteration crash): history%mix_* and its work arrays must
! survive from one iteration's M-step to the next iteration's E-step -- they are freed ONLY by
! kill or by the rank-change resize at iteration start, never by per-iteration cleanup.
type :: flex_fit
    class(flex_gpu_pass),  pointer     :: pass     => null()
    integer                            :: gpu_slot = 0
    type(flex_fit_spec)                :: spec
    type(flex_fit_model)               :: model
    type(flex_fit_history)             :: history
    type(flex_polar_bank), allocatable :: estep
    type(flex_fit_mstep)               :: mstep
    type(flex_fit_diag)                :: diag
    type(flex_fit_iter)                :: iter
  contains
    procedure, pass(fit) :: borrow => flex_fit_borrow
    procedure, pass(fit) :: new  => flex_fit_new
    procedure, pass(fit) :: kill => flex_fit_kill
end type flex_fit

! Cross-fit-FSC driver context, one per driver loop (fit_engine_iterate, entered through
! probe_subspace_iteration or run_flex_pca_paired): the paired master's per-iteration record
! writer and the SSNR ridge (arm 1, hard-wired in xfsc_setup) built from record t-1. fit_iter_finish
! stashes the writer payloads in probe_fit_t; the driver owns every consumer decision.
type :: xfsc_ctx_t
    logical                          :: l_writer = .false. ! this driver writes records (paired master)
    logical                          :: l_any    = .false. ! ridge or writer live -> artifact state resident
    logical                          :: l_loaded = .false. ! artifact reloaded from disk (restart-complete series)
    logical                          :: l_paired = .false. ! this driver is the paired engine
    integer                          :: v_reg    = 0       ! arms: 0 internal / 1 cross / 2 blend
    integer                          :: klo      = 6       ! low-resolution exemption index (reslim_ind analog)
    integer                          :: filtsz   = 0
    type(crossfsc_file), allocatable :: xf
  contains
    procedure :: new  => xfsc_ctx_new
    procedure :: kill => xfsc_ctx_kill
end type xfsc_ctx_t

type :: flex_host_storage
    integer(int64) :: model, selection, warm, packed, accum, batch, thread, statistics, cluster, fold_slots
end type flex_host_storage

contains

    pure type(flex_host_storage) function flex_fit_bytes( crop, rank, rows, mixture, slots, expanded ) result( b )
        integer, intent(in) :: crop, rank, rows, mixture, slots, expanded
        integer(int64) :: k, m, n, half, sums, pairs
        k = rank
        m = mixture
        n = int(crop,int64)**3
        half = (crop+1_int64)*(2*crop)**2
        pairs = k*(k+1)/2
        ! The previous real basis and the mean and basis lattice volumes with their transforms.
        b%model = 4*n*k+(k+1)*(4*n+8*half)
        b%selection = 4_int64*rows*4
        b%warm = 8*k*rows
        b%packed = 2*(4*pairs+8*k)*slots
        b%accum = 2*(4*pairs+8*k)*expanded
        b%batch = 8*(k+k*k)+12
        b%thread = 8*(4*k*k+5*k+5)+4
        b%statistics = 16*k
        sums = 0
        if( m > 0 )then
            ! dm and mxa moments, shared covariance, its inverse and cached prior factors.
            sums = 8*(m*(1+k+k*k)+k*k)
            b%statistics = b%statistics+sums+8*(2*k*k+2*k*m+3*m)
            b%thread = b%thread+sums+8*(k+k*m+2*m)
        endif
        b%cluster = 2*b%warm+8_int64*rows+8*(k*k+m*k)
        b%fold_slots = 4*(expanded+1_int64)
    end function flex_fit_bytes

    subroutine xfsc_ctx_new( self )
        class(xfsc_ctx_t), intent(inout) :: self
        call self%kill
        allocate(self%xf)
    end subroutine xfsc_ctx_new

    subroutine xfsc_ctx_kill( self )
        class(xfsc_ctx_t), intent(inout) :: self
        if( allocated(self%xf) )then
            call self%xf%kill
            deallocate(self%xf)
        endif
        self%l_writer = .false.; self%l_any = .false.; self%l_loaded = .false.
        self%l_paired = .false.; self%v_reg = 0
        self%klo = 6; self%filtsz = 0
    end subroutine xfsc_ctx_kill

    ! Construct a fit shell: identity, file namespaces and the fit's particle selection.
    ! Model handles (basis/eigvals/sig2), the stage subsample and all iteration state are
    ! populated by the driver, mirroring the single-fit initialisation order.
    subroutine flex_fit_new( fit, id, fprefix, meta_fname, sel )
        class(flex_fit),      intent(inout) :: fit
        integer,              intent(in)    :: id
        character(len=*),     intent(in)    :: fprefix, meta_fname
        type(flex_selection), intent(in)    :: sel
        call fit%kill
        fit%spec%id         = id
        fit%spec%fprefix    = fprefix
        fit%spec%meta_fname = meta_fname
        fit%spec%sel        = sel
        allocate(fit%estep)
    end subroutine flex_fit_new

    ! The paired fits own distinct accumulations. The joint fit reuses the first slot.
    subroutine flex_fit_borrow( fit, pass, slot )
        class(flex_fit),              intent(inout) :: fit
        class(flex_gpu_pass), target, intent(inout) :: pass
        integer,                      intent(in)    :: slot
        fit%pass => pass
        fit%gpu_slot = slot
    end subroutine flex_fit_borrow

    ! Free everything a fit may hold, in dependency order: the per-iteration workspace first (in
    ! case a crash or early exit left it allocated), the diagnostics, the M-step system with its
    ! paired-merge stash, the polar bank, the cross-iteration history (the MCFA state is freed
    ! ONLY here or by the rank-change resize -- see the lifecycle contract), the model handles,
    ! and finally the identity and selection.
    subroutine flex_fit_kill( fit )
        class(flex_fit), intent(inout) :: fit
        call fit%iter%kill
        call fit%diag%kill
        nullify(fit%pass)
        fit%gpu_slot = 0
        call fit%mstep%kill
        if( allocated(fit%estep) )then
            call fit%estep%kill
            deallocate(fit%estep)
        endif
        call fit%history%kill
        call fit%model%kill
        call fit%spec%kill
    end subroutine flex_fit_kill

    subroutine flex_fit_spec_kill( self )
        class(flex_fit_spec), intent(inout) :: self
        if( allocated(self%ppinds) ) deallocate(self%ppinds)
        call self%sel%kill
        call self%fprefix%kill
        call self%meta_fname%kill
        self%id = 0; self%npp = 0; self%npp_global = 0
    end subroutine flex_fit_spec_kill

    subroutine flex_fit_history_kill( self )
        class(flex_fit_history), intent(inout) :: self
        integer :: q
        ! ---- MCFA mixture state (see the fit's lifecycle contract) ----
        if( allocated(self%mix_xi)   ) deallocate(self%mix_xi)
        if( allocated(self%mix_Om)   ) deallocate(self%mix_Om)
        if( allocated(self%mix_Ominv)) deallocate(self%mix_Ominv)
        if( allocated(self%mix_pi)   ) deallocate(self%mix_pi)
        if( allocated(self%mix_Omxi) ) deallocate(self%mix_Omxi)
        if( allocated(self%mix_xiOx) ) deallocate(self%mix_xiOx)
        if( allocated(self%mix_lpi)  ) deallocate(self%mix_lpi)
        if( allocated(self%rhs0th)   ) deallocate(self%rhs0th)
        if( allocated(self%mkth)     ) deallocate(self%mkth)
        if( allocated(self%lwth)     ) deallocate(self%lwth)
        if( allocated(self%rkth)     ) deallocate(self%rkth)
        if( allocated(self%mxa_sr)   ) deallocate(self%mxa_sr)
        if( allocated(self%mxa_sm)   ) deallocate(self%mxa_sm)
        if( allocated(self%mxa_smm)  ) deallocate(self%mxa_smm)
        if( allocated(self%mxa_sainv)) deallocate(self%mxa_sainv)
        if( allocated(self%dm_sr)    ) deallocate(self%dm_sr)
        if( allocated(self%dm_sm)    ) deallocate(self%dm_sm)
        if( allocated(self%dm_smm)   ) deallocate(self%dm_smm)
        if( allocated(self%dm_sai)   ) deallocate(self%dm_sai)
        self%l_mix_active = .false.; self%l_mix_used = .false.
        ! ---- previous-basis images ----
        if( allocated(self%prev_real) )then
            do q = 1, size(self%prev_real)
                call self%prev_real(q)%kill
            end do
            deallocate(self%prev_real)
        endif
        self%l_converged = .false.
    end subroutine flex_fit_history_kill

    subroutine flex_fit_diag_kill( self )
        class(flex_fit_diag), intent(inout) :: self
        ! ---- cross-fit-FSC per-fit payloads (the artifact on disk is the persistent series) ----
        self%l_xf_harvest = .false.
        if( allocated(self%xf_h_e)    ) deallocate(self%xf_h_e)
        if( allocated(self%xf_h_o)    ) deallocate(self%xf_h_o)
        if( allocated(self%xf_invtau2)) deallocate(self%xf_invtau2)
        if( allocated(self%sec_bank_thr)  ) deallocate(self%sec_bank_thr)
        if( allocated(self%sec_ring_thr)  ) deallocate(self%sec_ring_thr)
        if( allocated(self%sec_exact_thr) ) deallocate(self%sec_exact_thr)
        if( allocated(self%sec_solve_thr) ) deallocate(self%sec_solve_thr)
        if( allocated(self%gam_dbg)   ) deallocate(self%gam_dbg)
    end subroutine flex_fit_diag_kill

    subroutine flex_fit_iter_kill( self )
        class(flex_fit_iter), intent(inout) :: self
        integer :: q, ithr
        if( allocated(self%prior)  ) deallocate(self%prior)
        if( allocated(self%Gth)    ) deallocate(self%Gth)
        if( allocated(self%Ath)    ) deallocate(self%Ath)
        if( allocated(self%bth)    ) deallocate(self%bth)
        if( allocated(self%cth)    ) deallocate(self%cth)
        if( allocated(self%zth)    ) deallocate(self%zth)
        if( allocated(self%Ainvth) ) deallocate(self%Ainvth)
        if( allocated(self%Acpth)  ) deallocate(self%Acpth)
        if( allocated(self%hth)    ) deallocate(self%hth)
        if( allocated(self%nll_thr)) deallocate(self%nll_thr)
        if( allocated(self%zbatch) ) deallocate(self%zbatch)
        if( allocated(self%dens)   ) deallocate(self%dens)
        if( allocated(self%valid)  ) deallocate(self%valid)
        if( allocated(self%valid_e)) deallocate(self%valid_e)
        if( allocated(self%valid_o)) deallocate(self%valid_o)
        if( allocated(self%gam_thr)) deallocate(self%gam_thr)
        if( allocated(self%gam_acc)) deallocate(self%gam_acc)
        if( allocated(self%gam_sum)) deallocate(self%gam_sum)
        if( allocated(self%nval_thr)) deallocate(self%nval_thr)
        if( allocated(self%mean_fpl) )then
            do ithr = 1, size(self%mean_fpl)
                call cleanup_plane(self%mean_fpl(ithr))
            end do
            deallocate(self%mean_fpl)
        endif
        if( allocated(self%mean_es) )then
            do ithr = 1, size(self%mean_es)
                call self%mean_es(ithr)%kill
            end do
            deallocate(self%mean_es)
        endif
        if( allocated(self%basis_fpls) )then
            do ithr = 1, size(self%basis_fpls,2)
                do q = 1, size(self%basis_fpls,1)
                    call cleanup_plane(self%basis_fpls(q,ithr))
                end do
            end do
            deallocate(self%basis_fpls)
        endif
        self%iteration = 0
        self%nll_tot = 0.d0; self%nval = 0
    end subroutine flex_fit_iter_kill

    ! Hand the fit's reducible sums to the payload value without copying: Gamma, the packed kernels and
    ! right-hand sides, the scalars, and the particle order and the mixture reduce buffers.
    ! probe_part_restore gives them back.
    subroutine probe_part_borrow( part, fit )
        type(flex_probe_part), intent(inout) :: part
        class(flex_fit),       intent(inout) :: fit
        part%iteration = fit%iter%iteration
        part%fit_id = fit%spec%id
        part%nrows = 0
        call move_alloc(fit%spec%ppinds, part%pinds)
        part%ncomp   = fit%model%ncomp
        part%nval    = fit%iter%nval
        part%nll_sum = fit%iter%nll_tot
        call move_alloc(fit%iter%gam_sum,  part%gam_sum)
        call move_alloc(fit%mstep%kpk_e,   part%kpk_e)
        call move_alloc(fit%mstep%kpk_o,   part%kpk_o)
        call move_alloc(fit%mstep%rpk_e,   part%rpk_e)
        call move_alloc(fit%mstep%rpk_o,   part%rpk_o)
        part%l_mix_borrowed = fit%spec%l_mix_req
        if( fit%spec%l_mix_req )then
            call move_alloc(fit%history%dm_sr,  part%mix_sr)
            call move_alloc(fit%history%dm_sm,  part%mix_sm)
            call move_alloc(fit%history%dm_smm, part%mix_smm)
            call move_alloc(fit%history%dm_sai, part%mix_sainv)
            if( .not. fit%history%l_mix_used ) call move_alloc(fit%model%z, part%z_warm)
        endif
    end subroutine probe_part_borrow

    subroutine probe_part_restore( part, fit )
        type(flex_probe_part), intent(inout) :: part
        class(flex_fit),       intent(inout) :: fit
        fit%iter%nval    = part%nval
        fit%iter%nll_tot = part%nll_sum
        call move_alloc(part%gam_sum, fit%iter%gam_sum)
        call move_alloc(part%kpk_e,   fit%mstep%kpk_e)
        call move_alloc(part%kpk_o,   fit%mstep%kpk_o)
        call move_alloc(part%rpk_e,   fit%mstep%rpk_e)
        call move_alloc(part%rpk_o,   fit%mstep%rpk_o)
        call move_alloc(part%pinds, fit%spec%ppinds)
        if( part%l_mix_borrowed )then
            call move_alloc(part%mix_sr,    fit%history%dm_sr)
            call move_alloc(part%mix_sm,    fit%history%dm_sm)
            call move_alloc(part%mix_smm,   fit%history%dm_smm)
            call move_alloc(part%mix_sainv, fit%history%dm_sai)
            if( allocated(part%z_warm) ) call move_alloc(part%z_warm, fit%model%z)
            part%l_mix_borrowed = .false.
        endif
    end subroutine probe_part_restore

    ! The fields of fit ifit in a part's slot: rank K, nrows rows, a mixture of size M (0: none), the warm-up latents
    ! of the rows with l_warm, packed kernels and right-hand sides of shapes kshape and rshape for each half
    subroutine add_probe_fit_fields( layout, ifit, rank, nrows, mixture, l_warm, kshape, rshape )
        use simple_part_layout, only: part_layout, PX_I4, PX_R4, PX_R8, PX_C4
        class(part_layout), intent(inout) :: layout
        integer,            intent(in)    :: ifit, rank, nrows, mixture, kshape(2), rshape(2)
        logical,            intent(in)    :: l_warm
        integer(int64) :: k, m, r, nk, nr
        integer        :: b
        b  = PROBE_FIELDS * (ifit - 1)
        k  = int(rank, int64)
        m  = int(mixture, int64)
        r  = int(nrows, int64)
        nk = int(kshape(1), int64) * int(kshape(2), int64)
        nr = int(rshape(1), int64) * int(rshape(2), int64)
        call layout%add(b + PF_META,  PX_I4, int(PF_NMETA, int64))
        call layout%add(b + PF_ROWS,  PX_I4, r)
        call layout%add(b + PF_GAMMA, PX_R8, k)
        call layout%add(b + PF_NLL,   PX_R8, 1_int64)
        if( mixture > 0 )then
            call layout%add(b + PF_MIX_SR,  PX_R8, m)
            call layout%add(b + PF_MIX_SM,  PX_R8, k * m)
            call layout%add(b + PF_MIX_SMM, PX_R8, k * k * m)
            call layout%add(b + PF_MIX_SAI, PX_R8, k * k)
        endif
        if( l_warm ) call layout%add(b + PF_WARM, PX_R8, r * k)
        call layout%add(b + PF_KPK_E, PX_R4, nk)
        call layout%add(b + PF_KPK_O, PX_R4, nk)
        call layout%add(b + PF_RPK_E, PX_C4, nr)
        call layout%add(b + PF_RPK_O, PX_C4, nr)
    end subroutine add_probe_fit_fields

    ! the fields of this part's fit ifit in a part's slot of nrows rows of the fit, at the sums it holds
    subroutine probe_part_add_fields( self, layout, ifit, nrows )
        use simple_part_layout, only: part_layout
        class(flex_probe_part), intent(in)    :: self
        class(part_layout),     intent(inout) :: layout
        integer,                intent(in)    :: ifit, nrows
        integer :: mixture
        if( .not. (allocated(self%kpk_e) .and. allocated(self%rpk_e)) ) THROW_HARD('a probe part without packed sums')
        mixture = 0
        if( allocated(self%mix_sr) ) mixture = size(self%mix_sr)
        call add_probe_fit_fields(layout, ifit, self%ncomp, nrows, mixture, allocated(self%z_warm), shape(self%kpk_e), &
            &shape(self%rpk_e))
    end subroutine probe_part_add_fields

    ! A worker's fit ifit into its part's slot (built by add_fields at its own rows): the identity, the rows'
    ! particle ids, the Gamma, likelihood and mixture sums, the warm-up latents and the packed sums
    subroutine probe_part_publish_fit( self, slot, ifit )
        use simple_part_exchange, only: part_slot
        class(flex_probe_part), intent(in)    :: self
        class(part_slot),       intent(inout) :: slot
        integer,                intent(in)    :: ifit
        integer,  pointer :: meta(:), rows(:)
        real(dp), pointer :: v(:), v2(:,:), v3(:,:,:)
        real,     pointer :: kv(:), kv2(:,:)
        complex,  pointer :: rv(:), rv2(:,:)
        integer :: b, mixture
        b = PROBE_FIELDS * (ifit - 1)
        mixture = 0
        if( allocated(self%mix_sr) ) mixture = size(self%mix_sr)
        meta => slot%i4(b + PF_META)
        meta =  [self%iteration, self%fit_id, self%ncomp, self%nval, size(self%pinds), mixture, shape(self%kpk_e), &
            &shape(self%rpk_e)]
        rows => slot%i4(b + PF_ROWS)
        rows =  self%pinds
        v    => slot%r8(b + PF_GAMMA)
        v    =  self%gam_sum
        v    => slot%r8(b + PF_NLL)
        v(1) =  self%nll_sum
        if( mixture > 0 )then
            v  => slot%r8(b + PF_MIX_SR)
            v  =  self%mix_sr
            v  => slot%r8(b + PF_MIX_SM)
            v2(1:size(self%mix_sm,1),1:size(self%mix_sm,2)) => v
            v2 =  self%mix_sm
            v  => slot%r8(b + PF_MIX_SMM)
            v3(1:size(self%mix_smm,1),1:size(self%mix_smm,2),1:size(self%mix_smm,3)) => v
            v3 =  self%mix_smm
            v  => slot%r8(b + PF_MIX_SAI)
            v2(1:size(self%mix_sainv,1),1:size(self%mix_sainv,2)) => v
            v2 =  self%mix_sainv
        endif
        if( allocated(self%z_warm) )then
            if( size(self%z_warm,1) /= size(self%pinds) ) THROW_HARD('probe latent row mismatch')
            v  => slot%r8(b + PF_WARM)
            v2(1:size(self%z_warm,1),1:size(self%z_warm,2)) => v
            v2 =  self%z_warm
        endif
        kv  => slot%r4(b + PF_KPK_E)
        kv2(1:size(self%kpk_e,1),1:size(self%kpk_e,2)) => kv
        kv2 =  self%kpk_e
        kv  => slot%r4(b + PF_KPK_O)
        kv2(1:size(self%kpk_o,1),1:size(self%kpk_o,2)) => kv
        kv2 =  self%kpk_o
        rv  => slot%c4(b + PF_RPK_E)
        rv2(1:size(self%rpk_e,1),1:size(self%rpk_e,2)) => rv
        rv2 =  self%rpk_e
        rv  => slot%c4(b + PF_RPK_O)
        rv2(1:size(self%rpk_o,1),1:size(self%rpk_o,2)) => rv
        rv2 =  self%rpk_o
    end subroutine probe_part_publish_fit

    ! Adds the next part's fit ifit from its slot to these sums: its identity checked against this fit (iteration, fit,
    ! rank, mixture size, kernel and right-hand side shapes), its rows against the next rows of this fit's order; its
    ! valid count, Gamma, likelihood, mixture statistics and packed sums added, its warm-up latents copied to its rows
    subroutine probe_part_add_fit( self, slot, ifit )
        use simple_part_exchange, only: part_slot
        class(flex_probe_part), intent(inout) :: self
        class(part_slot),       intent(inout) :: slot
        integer,                intent(in)    :: ifit
        integer,  pointer :: meta(:), rows(:)
        real(dp), pointer :: v(:), v2(:,:), v3(:,:,:)
        real,     pointer :: kv(:), kv2(:,:), ke(:,:)
        complex,  pointer :: rv(:), rv2(:,:), re(:,:)
        integer :: b, nrows, first, last, mixture
        b = PROBE_FIELDS * (ifit - 1)
        meta => slot%i4(b + PF_META)
        if( size(meta) /= PF_NMETA ) THROW_HARD('a probe part without its identity')
        if( meta(1) /= self%iteration .or. meta(2) /= self%fit_id ) THROW_HARD('wrong probe iteration or fit')
        if( meta(3) /= self%ncomp ) THROW_HARD('probe part per-fit ncomp mismatch')
        if( any(meta(7:8) /= shape(self%kpk_e)) .or. any(meta(9:10) /= shape(self%rpk_e)) ) &
            &THROW_HARD('probe part kernel shape mismatch (part from another lattice, band or rank)')
        mixture = 0
        if( allocated(self%mix_sr) ) mixture = size(self%mix_sr)
        if( meta(6) /= mixture ) THROW_HARD('probe part per-fit kmix mismatch')
        nrows = meta(5)
        if( nrows < 1 .or. nrows > size(self%pinds) - self%nrows ) THROW_HARD('invalid probe part length')
        if( meta(4) < 0 .or. meta(4) > nrows ) THROW_HARD('invalid probe valid count')
        rows => slot%i4(b + PF_ROWS)
        if( size(rows) /= nrows ) THROW_HARD('probe part rows incomplete')
        first = self%nrows + 1
        last  = self%nrows + nrows
        if( any(rows /= self%pinds(first:last)) ) THROW_HARD('probe part out of selection order')
        self%nrows = last
        v => slot%r8(b + PF_GAMMA)
        if( size(v) /= size(self%gam_sum) ) THROW_HARD('probe part Gamma incomplete')
        self%gam_sum = self%gam_sum + v
        v => slot%r8(b + PF_NLL)
        call check_len(size(v, kind=int64), 1_int64)
        self%nll_sum = self%nll_sum + v(1)
        self%nval    = self%nval + meta(4)
        if( mixture > 0 )then
            if( size(self%mix_sm,1) /= self%ncomp .or. size(self%mix_smm,1) /= self%ncomp .or. &
                &size(self%mix_sainv,1) /= self%ncomp ) THROW_HARD('probe part mixture accumulators have stale rank')
            v  => slot%r8(b + PF_MIX_SR)
            call check_len(size(v, kind=int64), size(self%mix_sr, kind=int64))
            self%mix_sr = self%mix_sr + v
            v  => slot%r8(b + PF_MIX_SM)
            call check_len(size(v, kind=int64), size(self%mix_sm, kind=int64))
            v2(1:size(self%mix_sm,1),1:size(self%mix_sm,2)) => v
            self%mix_sm = self%mix_sm + v2
            v  => slot%r8(b + PF_MIX_SMM)
            call check_len(size(v, kind=int64), size(self%mix_smm, kind=int64))
            v3(1:size(self%mix_smm,1),1:size(self%mix_smm,2),1:size(self%mix_smm,3)) => v
            self%mix_smm = self%mix_smm + v3
            v  => slot%r8(b + PF_MIX_SAI)
            call check_len(size(v, kind=int64), size(self%mix_sainv, kind=int64))
            v2(1:size(self%mix_sainv,1),1:size(self%mix_sainv,2)) => v
            self%mix_sainv = self%mix_sainv + v2
        endif
        if( allocated(self%z_warm) )then
            v  => slot%r8(b + PF_WARM)
            call check_len(size(v, kind=int64), int(nrows, int64) * size(self%z_warm, 2, kind=int64))
            v2(1:nrows,1:size(self%z_warm,2)) => v
            self%z_warm(first:last,:) = v2
        endif
        kv  => slot%r4(b + PF_KPK_E)
        call check_len(size(kv, kind=int64), size(self%kpk_e, kind=int64))
        kv2(1:size(self%kpk_e,1),1:size(self%kpk_e,2)) => kv
        ke  => kv2
        kv  => slot%r4(b + PF_KPK_O)
        call check_len(size(kv, kind=int64), size(self%kpk_o, kind=int64))
        kv2(1:size(self%kpk_o,1),1:size(self%kpk_o,2)) => kv
        !$omp parallel workshare default(shared)
        self%kpk_e = self%kpk_e + ke
        self%kpk_o = self%kpk_o + kv2
        !$omp end parallel workshare
        rv  => slot%c4(b + PF_RPK_E)
        call check_len(size(rv, kind=int64), size(self%rpk_e, kind=int64))
        rv2(1:size(self%rpk_e,1),1:size(self%rpk_e,2)) => rv
        re  => rv2
        rv  => slot%c4(b + PF_RPK_O)
        call check_len(size(rv, kind=int64), size(self%rpk_o, kind=int64))
        rv2(1:size(self%rpk_o,1),1:size(self%rpk_o,2)) => rv
        !$omp parallel workshare default(shared)
        self%rpk_e = self%rpk_e + re
        self%rpk_o = self%rpk_o + rv2
        !$omp end parallel workshare

    contains

        ! a field of the part's slot published shorter than this fit's sums
        subroutine check_len( n, nexpected )
            integer(int64), intent(in) :: n, nexpected
            if( n /= nexpected ) THROW_HARD('probe part sums incomplete')
        end subroutine check_len

    end subroutine probe_part_add_fit

    subroutine probe_part_kill( self )
        class(flex_probe_part), intent(inout) :: self
        if( self%l_mix_borrowed ) THROW_HARD('probe_part_kill: borrowed mixture buffers were never restored')
        if( allocated(self%gam_sum) )   deallocate(self%gam_sum)
        if( allocated(self%kpk_e) )     deallocate(self%kpk_e)
        if( allocated(self%kpk_o) )     deallocate(self%kpk_o)
        if( allocated(self%rpk_e) )     deallocate(self%rpk_e)
        if( allocated(self%rpk_o) )     deallocate(self%rpk_o)
        if( allocated(self%mix_sr) )    deallocate(self%mix_sr)
        if( allocated(self%mix_sm) )    deallocate(self%mix_sm)
        if( allocated(self%mix_smm) )   deallocate(self%mix_smm)
        if( allocated(self%mix_sainv) ) deallocate(self%mix_sainv)
        if( allocated(self%z_warm) ) deallocate(self%z_warm)
        if( allocated(self%pinds) ) deallocate(self%pinds)
        self%iteration = 0; self%fit_id = 0
        self%ncomp = 0; self%nval = 0; self%nll_sum = 0.d0; self%nrows = 0
    end subroutine probe_part_kill

    subroutine cleanup_plane( fpl )
        type(fplane_type), intent(inout) :: fpl
        if( allocated(fpl%cmplx_plane)    ) deallocate(fpl%cmplx_plane)
        if( allocated(fpl%ctfsq_plane)    ) deallocate(fpl%ctfsq_plane)
        if( allocated(fpl%transfer_plane) ) deallocate(fpl%transfer_plane)
    end subroutine cleanup_plane

end module simple_flex_pca_fit_types
