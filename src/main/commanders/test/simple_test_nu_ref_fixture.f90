!@descr: one sequence of the nonuniform filter on a half pair, on the host or on its device, measured against the double-precision reference
! The filter's bank, labels, composition and each label's candidate beside the reference's, as the measures a test
! judges: the master step's reference test on saved iterations, the device's unit test on a phantom. The bounds of
! the device are here, for both.
module simple_test_nu_ref_fixture
use simple_defs,                    only: dp
use simple_image,                   only: image
use simple_nu_filter_device,        only: nu_filter_device
use simple_test_master_ref_fixture, only: ref_nu_sigma0, ref_nu_candidate, ref_nu_unary, ref_nu_smooth, ref_nu_levels, &
    &ref_nu_beta, ref_nu_potts, ref_nu_compose, rel_rms
implicit none

public :: nu_ref_measures, measure_nu_against_ref
public :: NU_DEVICE_CAND_TOL, NU_DEVICE_COMP_TOL, NU_DEVICE_LABEL_SHARE, NU_DEVICE_RUNG_STEP
private

! the nonuniform filter's device against the reference: its candidates and composed halves (relative rms on the
! support), the share of support voxels whose label differs and the largest rung step allowed
real,    parameter :: NU_DEVICE_CAND_TOL = 9.3e-7, NU_DEVICE_COMP_TOL = 5.4e-7, NU_DEVICE_LABEL_SHARE = 4.5e-4
integer, parameter :: NU_DEVICE_RUNG_STEP = 1

! what one sequence measured against the reference; a relative rms is over the support
type :: nu_ref_measures
    real(dp) :: noise       = 0._dp  ! the noise level's relative difference
    real(dp) :: cand        = 0._dp  ! the candidates' largest relative rms over the labels and halves
    real(dp) :: raw         = -1._dp ! the raw costs' largest; -1 on the device, where the costs stay
    real(dp) :: own         = -1._dp ! the smoothed costs' largest; -1 on the device
    real(dp) :: comp_even   = 0._dp  ! the composed even half's relative rms, on the labels the filter chose
    real(dp) :: comp_odd    = 0._dp
    real     :: label_share = 0.     ! the share of the support's voxels whose label is not the reference's
    integer  :: label_step  = 0      ! the largest rung difference among them
    integer  :: nlab        = 0      ! the bank's labels
    integer  :: nsupp       = 0      ! the support's voxels
end type nu_ref_measures

contains

    ! The filter of the pair e, o on the sphere of mskdiam, its bank capped from res0143 (both in Angstrom), with the
    ! auxiliary pair and the envelope where given, on the device where given; the reference carries the planted error
    ! plant. Leaves no filter state behind
    subroutine measure_nu_against_ref( e, o, mskdiam, res0143, plant, m, aux_e, aux_o, env, device )
        use simple_nu_filter,      only: setup_nu_dmats, optimize_nu_cutoff_finds, nu_filter_vols, cleanup_nu_filter, &
            &taper_nu_cutoffs
        use simple_nu_filter_vars, only: cutoff_finds, nu_lmask, nu_mask_vox, n_nu_mask, raw_dmats_mask, dmats_mask, &
            &filtmap, soft_labels, candidate_coords, nu_l_report, nu_aux_replacement_label
        type(image),                       intent(in)    :: e, o
        real,                              intent(in)    :: mskdiam, res0143
        integer,                           intent(in)    :: plant
        type(nu_ref_measures),             intent(out)   :: m
        type(image),             optional, intent(in)    :: aux_e(:), aux_o(:)
        type(image),             optional, intent(in)    :: env
        class(nu_filter_device), optional, intent(inout) :: device
        type(image) :: ce, co
        real,     allocatable :: rm_e(:,:,:), rm_o(:,:,:), hraw(:,:,:,:), hown(:,:,:,:), hce(:,:,:,:), hco(:,:,:,:)
        real,     allocatable :: comp_e(:,:,:), comp_o(:,:,:), lp(:), aux_res(:)
        real(dp), allocatable :: rce(:,:,:,:), rco(:,:,:,:), rraw(:,:,:,:), rown(:,:,:,:), soft(:,:,:), refc(:,:,:)
        integer,  allocatable :: sel(:,:,:), hlab(:,:,:)
        logical,  allocatable :: lmask(:,:,:)
        real(dp) :: sigma0, beta
        real     :: hsigma0, smpd
        integer  :: ldim(3), n, nlab, l, iv, i, j, k
        logical  :: l_report
        ldim     = e%get_ldim()
        n        = ldim(1)
        smpd     = e%get_smpd()
        l_report = nu_l_report
        nu_l_report = .false.
        rm_e = e%get_rmat()
        rm_o = o%get_rmat()
        allocate(aux_res(0))
        if( present(aux_e) ) aux_res = [res0143]
        call setup_nu_dmats(e, o, mskdiam, aux_res, aux_e, aux_o, fsc_res=res0143, device=device)
        nlab    = size(cutoff_finds)
        lmask   = nu_lmask
        m%nlab  = nlab
        m%nsupp = count(lmask)
        ! the device's costs stay on it: judged there through the labels they choose
        if( .not. present(device) )then
            allocate(hraw(n,n,n,nlab), hown(n,n,n,nlab), source=0.)
            do iv = 1, n_nu_mask
                i = nu_mask_vox(1,iv)
                j = nu_mask_vox(2,iv)
                k = nu_mask_vox(3,iv)
                hraw(i,j,k,:) = raw_dmats_mask(iv,:)
                hown(i,j,k,:) = dmats_mask(iv,:)
            end do
        endif
        hsigma0 = e%nu_objective_noise_scale(o, nu_lmask)
        call optimize_nu_cutoff_finds(device)
        hlab = int(filtmap)
        if( present(env) )then
            call taper_nu_cutoffs(env)
            allocate(soft(n,n,n), source=1._dp)
            do iv = 1, n_nu_mask
                soft(nu_mask_vox(1,iv),nu_mask_vox(2,iv),nu_mask_vox(3,iv)) = real(soft_labels(iv),dp)
            end do
        endif
        call nu_filter_vols(ce, co, e, o, device=device)
        comp_e = ce%get_rmat()
        comp_o = co%get_rmat()
        call ce%kill
        call co%kill
        ! the filter's candidates: each label forced on the support (label 1's candidate elsewhere), hard labels
        if( allocated(soft_labels) ) deallocate(soft_labels)
        allocate(hce(n,n,n,nlab), hco(n,n,n,nlab))
        do l = 1, nlab
            filtmap = 1
            where( nu_lmask ) filtmap = int(l, kind(filtmap))
            call nu_filter_vols(ce, co, e, o, device=device)
            hce(:,:,:,l) = ce%get_rmat()
            hco(:,:,:,l) = co%get_rmat()
            call ce%kill
            call co%kill
        end do
        ! the reference: the labels' limits are the filter's cut-offs (the auxiliary label's the pair's resolution)
        allocate(lp(nlab))
        do l = 1, nlab
            lp(l) = real(n) * smpd / real(cutoff_finds(l))
        end do
        if( nu_aux_replacement_label > 0 ) lp(nu_aux_replacement_label) = res0143
        allocate(rce(n,n,n,nlab), rco(n,n,n,nlab), rraw(n,n,n,nlab), rown(n,n,n,nlab))
        sigma0  = ref_nu_sigma0(rm_e, rm_o, lmask)
        m%noise = abs(real(hsigma0,dp) - sigma0) / sigma0
        do l = 1, nlab
            if( l == nu_aux_replacement_label )then
                rce(:,:,:,l) = real(aux_e(1)%get_rmat(), dp)
                rco(:,:,:,l) = real(aux_o(1)%get_rmat(), dp)
            else
                rce(:,:,:,l) = ref_nu_candidate(rm_e, cutoff_finds(l))
                rco(:,:,:,l) = ref_nu_candidate(rm_o, cutoff_finds(l))
            endif
            m%cand = max(m%cand, rel_rms(hce(:,:,:,l), rce(:,:,:,l), lmask), rel_rms(hco(:,:,:,l), rco(:,:,:,l), lmask))
            rraw(:,:,:,l) = ref_nu_unary(rm_e, rm_o, rce(:,:,:,l), rco(:,:,:,l), lmask, sigma0)
            rown(:,:,:,l) = ref_nu_smooth(rraw(:,:,:,l), lmask, lp(l), smpd, plant)
        end do
        if( .not. present(device) )then
            m%raw = 0._dp
            m%own = 0._dp
            do l = 1, nlab
                m%raw = max(m%raw, rel_rms(hraw(:,:,:,l), rraw(:,:,:,l), lmask))
                m%own = max(m%own, rel_rms(hown(:,:,:,l), rown(:,:,:,l), lmask))
            end do
        endif
        sel  = ref_nu_levels(rraw, rown, lmask, lp, smpd)
        beta = ref_nu_beta(rown, lmask)
        call ref_nu_potts(sel, rown, lmask, real(candidate_coords,dp), beta, plant)
        m%label_share = real(count(lmask .and. sel /= hlab)) / real(max(1, m%nsupp))
        m%label_step  = maxval(abs(sel - hlab), mask=lmask)
        ! the composition on the filter's own labels, so a label the two pick apart does not count against it; soft is
        ! absent without an envelope
        refc        = ref_nu_compose(rce, hlab, lmask, plant, soft)
        m%comp_even = rel_rms(comp_e, refc)
        refc        = ref_nu_compose(rco, hlab, lmask, plant, soft)
        m%comp_odd  = rel_rms(comp_o, refc)
        call cleanup_nu_filter
        nu_l_report = l_report
    end subroutine measure_nu_against_ref

end module simple_test_nu_ref_fixture
