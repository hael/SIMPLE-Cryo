!@descr: the PCG master's final and diagnostic products: a final's pairs and displays, the mask-corrected FSC, a solve's record
submodule (simple_rec3D_master) simple_rec3D_master_products
use simple_defs,                 only: logfhandle, STDLEN
use simple_defs_fname,           only: FINAL_STATE_FBODY, MRC_EXT, NUFILT_SUFFIX, NULOCRES_SUFFIX
use simple_estimate_ssnr,        only: get_resolution
use simple_fileio,               only: add2fbody, arr2file, basename, fname2ext, fopen, get_fbody, get_fpath
use simple_final_halfmaps,       only: build_final_mask, final_window_on_mask
use simple_halfmap_diagnostics,  only: certify_spherical_fsc, correct_iteration_fsc, write_halfmap_diagnostics, &
    &write_support_provenance
use simple_memory_monitor,       only: mem_report
use simple_nu_filter_device,     only: NU_DEVICE_LABELS
use simple_nu_state_filter,      only: nonuniform_filter_state, nu_aux_member
use simple_postprocess_strategy, only: write_state_display
use simple_rec3D_exec,           only: build_rec_density_support, calculate_rec_state_diagnostics, final_raw_file, &
    &rec_density_support_enabled
use simple_reconstructor,        only: write_closed_form_diagnostics
use simple_refine3D_fnames,      only: refine3D_fsc_fname, refine3D_nu_envmask_fname, refine3D_resolution_txt_fbody, &
    &refine3D_state_halfvol_fname, refine3D_state_vol_fname, SPHERE_AVG_SUFFIX
use simple_refine3D_provenance,  only: begin_reference_set, preserve_reference_fsc, publish_reference_set
use simple_string_utils,         only: int2str_pad, log_item
use simple_syslib,               only: del_file, file_exists
use simple_timer,                only: tic, toc
use simple_vol_pproc_policy,     only: remove_display_products, state_envelope_fname
implicit none
#include "simple_local_flags.inc"

contains

    ! The pair's diagnostics and its curve, corrected, written and certified; a final's pairs first; l_skip: a
    ! startup seed ends here
    module subroutine measure_state_fsc( self, l_skip )
        class(rec3D_master), target, intent(inout) :: self
        logical,                     intent(out)   :: l_skip
        l_skip = .true.
        if( self%l_final_halfmaps ) call self%solve_final_pairs()
        self%fname_fsc = refine3D_fsc_fname(self%state)
        self%t_state_phase = tic()
        if( .not. self%sphere_replay ) call calculate_rec_state_diagnostics(self%state, 'DISTRIBUTED', self%prior_free_even, &
            &self%prior_free_odd, self%hm_diag, self%base_support_kind)
        ! a pair solved on the sphere is corrected here; the spherical replay's pair was corrected before its release
        if( self%l_correct_fsc .and. .not. self%sphere_replay )then
            call self%bootstrap_replay_window()
            call self%correct_pair_fsc(self%prior_free_even, self%prior_free_odd)
            self%time_fsc_excluded = self%time_fsc_excluded + self%time_last_correct
        endif
        self%raw_res0143_here = self%hm_diag%raw_res_fsc0143
        self%fsc_mask_here    = self%hm_diag%fsc_mask
        self%fsc_base        = self%hm_diag%fsc
        self%fsc             = self%hm_diag%fsc
        self%res0143s(self%state) = self%hm_diag%res_fsc0143
        self%res05s(self%state)   = self%hm_diag%res_fsc05
        self%cfars(self%state)    = self%hm_diag%cfar
        if( self%l_final_halfmaps )then
            ! the corrected curve of the full-box pair is the final's curve; cfar stays the base pair's
            self%fsc = self%final_meas%get_corrected()
            call get_resolution(self%fsc, self%hm_diag%res, self%res05s(self%state), self%res0143s(self%state))
            ! absent crossings take the half-map diagnostics' floor, as the iterations' do
            self%res05s(self%state)   = max(self%res05s(self%state),   2. * self%params%smpd_crop)
            self%res0143s(self%state) = max(self%res0143s(self%state), 2. * self%params%smpd_crop)
            call self%final_meas%log_check(self%fsc_base)
        endif
        if( self%startup_fsc )then
            call preserve_reference_fsc(refine3D_state_vol_fname(self%state), self%fname_fsc)
        else if( self%params%oritype == 'ptcl3D' )then
            call begin_reference_set(refine3D_state_vol_fname(self%state))
        endif
        call del_file(self%fname_fsc//'.sphere')
        call arr2file(self%fsc,self%fname_fsc)
        self%certify_curve = self%params%oritype == 'ptcl3D' .and. .not. self%l_final_halfmaps .and. &
            &(self%sphere_replay .or. self%base_support_kind == 'sphere')
        if( self%certify_curve ) call certify_spherical_fsc(self%fname_fsc,self%state,self%params%box_crop,self%params%smpd_crop, &
            &self%params%mskdiam,self%params%which_iter,self%params%msk_crop,self%hm_diag%fsc_mask)
        if( self%startup_fsc )then
            self%state_written(self%state) = .true.
            call self%prior_free_even%kill
            call self%prior_free_odd%kill
            if( L_BENCH_GLOB ) self%bt%rt_fsc = self%bt%rt_fsc + real(toc(self%t_state_phase),dp) - self%time_fsc_excluded
            return
        endif
        if( .not. self%l_final_halfmaps )then
            self%fname_restxt = resolve_rec_fsc_txt_fname(self%params, self%cline, self%state)
            call write_halfmap_diagnostics(self%hm_diag, self%fname_restxt)
            call self%fname_restxt%kill
        endif
        self%time_fsc_output = real(toc(self%t_state_phase),dp) - self%time_fsc_excluded
        if( self%deliver_display .and. .not. self%l_refinement )then
            if( L_BENCH_GLOB ) self%t_extra = tic()
            call remove_display_products(self%display_stem)
            if( L_BENCH_GLOB ) self%bt%rt_display_clear = self%bt%rt_display_clear + toc(self%t_extra)
        endif
        l_skip = .false.
    end subroutine measure_state_fsc

    ! The state's maps: the window beside them, the prior-free pair, its regularized replay, the shipped pair and
    ! average with their sidecar, and the average on the sphere
    module subroutine write_state_maps( self )
        class(rec3D_master), target, intent(inout) :: self
        self%fname_even = refine3D_state_halfvol_fname(self%state, 'even')
        self%fname_odd  = refine3D_state_halfvol_fname(self%state, 'odd')
        self%fname_vol  = refine3D_state_vol_fname(self%state)
        if( L_BENCH_GLOB ) self%t_extra = tic()
        call self%merged%copy(self%prior_free_even)
        call self%merged%add(self%prior_free_odd)
        call self%merged%mul(0.5)
        ! a prior-free pair on the sphere is the display's source itself; else the spherical replay left it
        if( .not. self%l_final_halfmaps .and. .not. self%l_base_support_constrained ) call self%sphere_avg%copy(self%merged)
        if( L_BENCH_GLOB ) self%bt%rt_pair_avg = self%bt%rt_pair_avg + toc(self%t_extra)
        if( self%l_final_halfmaps )then
            ! the working set's density mask is its support (absent without a usable one, and under automsk=no)
            if( L_BENCH_GLOB ) self%t_extra = tic()
            if( rec_density_support_enabled(self%params) .and. self%final_meas%has_support() )then
                call self%final_meas%get_support(self%density_mask)
                call self%density_mask%write(state_envelope_fname(self%state), del_if_exists=.true.)
                call self%density_mask%kill
            else
                call del_file(state_envelope_fname(self%state))
            endif
            if( L_BENCH_GLOB ) self%bt%rt_support_write = self%bt%rt_support_write + toc(self%t_extra)
        else if( rec_density_support_enabled(self%params) )then
            if( self%params%l_ml_reg .and. .not. self%l_state_support )then
                ! bootstrap: the pair solved on the sphere supplies the density window of its regularized replay
                if( L_BENCH_GLOB ) self%t_bench = tic()
                call self%lend_passes_device()
                call build_rec_density_support(self%params, self%state, self%merged, self%state_support_msk, 'current prior-free pair', &
                    &self%nu_device)
                if( associated(self%gpu_pass) ) call self%gpu_pass%return_nu_filter(self%nu_device)
                if( L_BENCH_GLOB ) self%bt%rt_support = self%bt%rt_support + toc(self%t_bench)
                self%l_state_support = .true.
                self%state_support_kind = 'density'
            endif
            ! the density window PCG installed on this state's reference, beside its maps for inspection
            if( L_BENCH_GLOB ) self%t_extra = tic()
            if( self%l_state_support )then
                call self%writer%write(self%state_support_msk, state_envelope_fname(self%state))
            else
                call del_file(state_envelope_fname(self%state))
            endif
            if( L_BENCH_GLOB ) self%bt%rt_support_write = self%bt%rt_support_write + toc(self%t_extra)
        endif
        self%time_map_output = 0.0_dp
        self%time_nu_filter  = 0.0_dp
        ! the prior-free pair on the reference's window, as the _unfil pair its readers take (start volumes,
        ! fractionate_model, the next support when no average on the sphere is beside it) whatever the regularization
        self%fname_even_unfil = refine3D_state_halfvol_fname(self%state, 'even', unfil=.true.)
        self%fname_odd_unfil  = refine3D_state_halfvol_fname(self%state, 'odd',  unfil=.true.)
        self%t_state_phase = tic()
        call self%writer%write(self%prior_free_even, self%fname_even_unfil)
        call self%writer%write(self%prior_free_odd, self%fname_odd_unfil)
        self%time_map_output = real(toc(self%t_state_phase),dp)
        if( self%params%l_ml_reg )then
            ! The ordinary global-ML replay starts from the prior-free pair.
            ! a final's regularized pair takes its recorded curve too, on whichever window it is solved
            call self%reduce_solve_state_pair(self%state, self%regularized_even, self%regularized_odd, self%n_even, self%n_odd, 'ml', self%fsc, &
                &self%prior_free_even, self%prior_free_odd)
            if( L_BENCH_GLOB ) self%t_extra = tic()
            call self%merged%kill
            call self%merged%copy(self%regularized_even)
            call self%merged%add(self%regularized_odd)
            call self%merged%mul(0.5)
            if( L_BENCH_GLOB ) self%bt%rt_pair_avg = self%bt%rt_pair_avg + toc(self%t_extra)
        endif
        self%t_state_phase = tic()
        self%l_shipped_support_constrained = merge(self%l_state_support, self%l_base_support_constrained, self%params%l_ml_reg)
        self%shipped_support_kind = self%base_support_kind
        if( self%params%l_ml_reg ) self%shipped_support_kind = self%state_support_kind
        if( self%params%l_ml_reg )then
            call self%writer%write(self%regularized_even, self%fname_even)
            call self%writer%write(self%regularized_odd, self%fname_odd)
        else if( self%l_atm_resolved )then
            ! the prior-free pair keeps its products under _base, the prior'd pair ships
            call self%write_atomic_prior_products(self%state)
            call self%atm_even%write(self%fname_even, del_if_exists=.true.)
            call self%atm_odd%write(self%fname_odd, del_if_exists=.true.)
            call self%merged%kill
            call self%merged%copy(self%atm_even)
            call self%merged%add(self%atm_odd)
            call self%merged%mul(0.5)
        else
            call self%writer%write(self%prior_free_even, self%fname_even)
            call self%writer%write(self%prior_free_odd, self%fname_odd)
        endif
        call self%writer%write(self%merged, self%fname_vol)
        ! the sidecar follows the published map, never precedes it
        if( self%params%l_ml_reg )then
            call write_support_provenance(self%fname_vol, self%l_shipped_support_constrained, 'regularized', self%shipped_support_kind)
        else if( self%l_atm_resolved )then
            call write_support_provenance(self%fname_vol, self%l_shipped_support_constrained, 'base', self%shipped_support_kind, &
                &atomic_prior=self%atomic_prior_provenance())
        else
            call write_support_provenance(self%fname_vol, self%l_shipped_support_constrained, 'base', self%shipped_support_kind)
        endif
        ! beside a reference on another window: the average on the sphere, the source of a later display
        self%fname_sphere_avg = add2fbody(self%fname_vol, MRC_EXT, SPHERE_AVG_SUFFIX)
        if( self%l_shipped_support_constrained .and. self%sphere_avg%exists() )then
            call self%writer%write(self%sphere_avg, self%fname_sphere_avg)
        else
            call del_file(self%fname_sphere_avg)
        endif
        self%time_map_output = self%time_map_output + real(toc(self%t_state_phase),dp)
    end subroutine write_state_maps

    ! the nonuniform filter of the state's maps, on the device the pass lends
    module subroutine filter_state_maps( self )
        class(rec3D_master), target, intent(inout) :: self
        class(image), pointer :: nu_density_window
        if( self%params%l_nonuniform )then
            ! NU competition: the bank from the current base pair, the ML pair as the
            ! auxiliary member
            self%t_state_phase = tic()
            self%eonames(1) = self%fname_even
            self%eonames(2) = self%fname_odd
            ! Density also uses a bootstrap replay window. Evidence calibration uses the base solve window.
            nullify(nu_density_window)
            if( self%l_base_support_constrained .or. (self%params%automsk == 'density' .and. self%l_state_support) ) &
                &nu_density_window => self%state_support_msk
            call mem_report('assembly.nu.begin', boundary=.true.)
            call self%mark_transfers(self%state, REC_XFER_REST)
            ! the pass lends the filter's device; one that was not made is an absent argument: the host filters
            if( associated(self%gpu_pass) ) call self%gpu_pass%lend_nu_filter(self%params%box_crop, NU_DEVICE_LABELS, self%nu_device)
            call nonuniform_filter_state(self%params, self%state, self%prior_free_even, self%prior_free_odd, &
                &self%regularized_even, self%regularized_odd, nu_aux_member(self%params), self%res0143s(self%state), self%fname_vol, self%eonames, &
                &self%align_lps(self%state), timings=self%bt%nu, density_window=nu_density_window, device=self%nu_device, &
                &kept_even=self%kept_even, kept_odd=self%kept_odd, writer=self%writer)
            call self%drop_kept_pair()
            if( associated(self%gpu_pass) ) call self%gpu_pass%return_nu_filter(self%nu_device)
            call self%mark_transfers(self%state, REC_XFER_NU)
            call mem_report('assembly.nu.end', boundary=.true.)
            self%time_nu_filter = real(toc(self%t_state_phase),dp)
        endif
    end subroutine filter_state_maps

    ! What binds the state's products: the certified curve, the reference set, the display, a final's record and
    ! the output diagnostics
    module subroutine publish_state( self )
        class(rec3D_master), target, intent(inout) :: self
        ! A final keeps the last matching envelope for inspection at its refinement sampling.
        if( L_BENCH_GLOB ) self%t_extra = tic()
        if( .not. self%l_final_halfmaps .and. self%params%automsk /= 'nu' ) call del_file(refine3D_nu_envmask_fname(self%state))
        if( self%certify_curve .and. self%align_lps(self%state) > TINY ) &
            &call certify_spherical_fsc(self%fname_fsc,self%state,self%params%box_crop,self%params%smpd_crop,self%params%mskdiam, &
                &self%params%which_iter,self%params%msk_crop,self%hm_diag%fsc_mask,self%align_lps(self%state))
        call self%hm_diag%kill
        if( L_BENCH_GLOB )then
            self%bt%rt_fsc = self%bt%rt_fsc + toc(self%t_extra)
            self%t_extra   = tic()
        endif
        self%eonames(1) = self%fname_even
        self%eonames(2) = self%fname_odd
        ! the record digests the state's maps: those handed to the writer are whole first
        call self%writer%join
        if( self%l_final_halfmaps ) call self%remove_iteration_nu_products()
        if( L_BENCH_GLOB )then
            self%bt%rt_write_wait = self%bt%rt_write_wait + toc(self%t_extra)
            self%t_extra          = tic()
        endif
        call publish_reference_set(self%params, self%build%spproj, self%build%spproj_field, self%state, self%fname_vol, &
            &self%eonames, self%fname_fsc, self%align_lps(self%state))
        if( L_BENCH_GLOB )then
            self%bt%rt_refset = self%bt%rt_refset + toc(self%t_extra)
            self%t_extra      = tic()
        endif
        if( self%l_display )then
            if( self%l_final_halfmaps )then
                call self%write_final_state_displays()
            else if( self%sphere_avg%exists() )then
                ! no mask and no low-pass companion; no mirror in a refinement iteration
                call self%lend_passes_device()
                call write_state_display(self%display_stem, self%sphere_avg, self%params, self%cline, self%state, .not. self%l_refinement .and. &
                    &(.not. self%cline%defined('mirr') .or. self%params%mirr /= 'no'), .false., .false., self%fsc, self%nu_device, self%writer)
                if( associated(self%gpu_pass) ) call self%gpu_pass%return_nu_filter(self%nu_device)
            else
                write(logfhandle,'(A)') log_item('POSTPROCESS', 'state '//int2str(self%state)//': no display, the '//&
                    &trim(self%base_support_kind)//' window was solved without a pair on the sphere')
            endif
        endif
        if( L_BENCH_GLOB )then
            self%bt%rt_display = self%bt%rt_display + toc(self%t_extra)
            self%t_extra       = tic()
        endif
        ! the record binds the products above: staged last
        if( self%l_final_halfmaps )then
            call self%final_meas%stage(self%fname_vol, self%merged)
            call self%final_meas%kill
        endif
        if( L_BENCH_GLOB )then
            self%bt%rt_final_measure = self%bt%rt_final_measure + toc(self%t_extra)
            self%t_extra             = tic()
        endif
        if( self%l_correct_fsc )then
            call write_output_diagnostics(self%state, 'distributed', self%time_map_output, self%time_fsc_output, self%time_nu_filter, &
                &self%fsc_mask_here, self%raw_res0143_here, self%res0143s(self%state), self%time_fsc_correct)
        else
            call write_output_diagnostics(self%state, 'distributed', self%time_map_output, self%time_fsc_output, self%time_nu_filter)
        endif
        if( L_BENCH_GLOB )then
            self%bt%rt_out_diag    = self%bt%rt_out_diag   + toc(self%t_extra)
            self%bt%rt_map_output  = self%bt%rt_map_output + self%time_map_output
            self%bt%rt_fsc         = self%bt%rt_fsc        + self%time_fsc_output
            self%bt%rt_nu_filter   = self%bt%rt_nu_filter  + self%time_nu_filter
            self%bt%nstates_solved = self%bt%nstates_solved + 1
            self%t_extra           = tic()
        endif
    end subroutine publish_state

    ! the state's maps named to the caller, and what the state held released
    module subroutine close_state( self )
        class(rec3D_master), target, intent(inout) :: self
        self%params%vols(self%state)      = self%fname_vol
        self%params%vols_even(self%state) = self%fname_even
        self%params%vols_odd(self%state)  = self%fname_odd
        call self%cline%set('vol'//int2str(self%state), self%fname_vol)
        self%state_written(self%state) = .true.
        call self%prior_free_even%kill
        call self%prior_free_odd%kill
        call self%sphere_avg%kill
        call self%fname_sphere_avg%kill
        call self%atm_even%kill
        call self%atm_odd%kill
        call self%atm_res%kill
        call self%atm_prior%kill
        if( allocated(self%atm_c) ) deallocate(self%atm_c)
        if( self%params%l_ml_reg )then
            call self%regularized_even%kill
            call self%regularized_odd%kill
        endif
        call self%fname_even_unfil%kill
        call self%fname_odd_unfil%kill
        call self%merged%kill
        call self%fname_even%kill
        call self%fname_odd%kill
        call self%fname_vol%kill
        call self%fname_fsc%kill
        if( allocated(self%fsc) ) deallocate(self%fsc)
        call self%mark_transfers(self%state, REC_XFER_REST)
        if( L_BENCH_GLOB ) self%bt%rt_state_close = self%bt%rt_state_close + toc(self%t_extra)
    end subroutine close_state

    ! A particle final's displays from the inputs its record binds, under the final stem;
    ! their B goes to the record
    module subroutine write_final_state_displays( self )
        use simple_vol_pproc_policy, only: write_final_displays
        class(rec3D_master), target, intent(inout) :: self
        type(image)  :: e, o
        type(string) :: source
        real         :: b, fit_from, fit_to, mskdiam
        call self%final_meas%display_inputs(e, o, mskdiam)
        call write_final_displays(string(FINAL_STATE_FBODY//int2str_pad(self%state,2)), e, o, mskdiam, &
            &self%fsc, self%cline%defined('bfac'), self%params%bfac, .not. self%cline%defined('mirr') .or. self%params%mirr /= 'no', &
            &b, source, fit_from, fit_to)
        call self%final_meas%set_display(b, source, fit_from, fit_to)
        call e%kill
        call o%kill
    end subroutine write_final_state_displays

    ! A particle final: the full-box pair from the base reduction's snapshot, M and the four
    ! curves of the full-box pair, the window (the support, or the sphere), then the base pair from the same
    ! snapshot on that window. No particle is read again.
    module subroutine solve_final_pairs( self )
        use simple_final_halfmaps, only: read_final_nu_envelope
        class(rec3D_master), target, intent(inout) :: self
        type(image)             :: full_even, full_odd, avg, support, nu_mask
        type(string)            :: nu_source
        character(len=16)       :: support_origin
        integer(timer_int_kind) :: t_measure
        integer                 :: ne, no
        logical                 :: l_nu
        call self%reduce_solve_state_pair(self%state, full_even, full_odd, ne, no, 'fullbox')
        if( ne /= self%n_even .or. no /= self%n_odd ) THROW_HARD('full-box final pair populations differ from the reduction')
        if( L_BENCH_GLOB ) t_measure = tic()
        call avg%copy(full_even)
        call avg%add(full_odd)
        call avg%mul(0.5)
        call build_final_mask(self%params, avg, support, support_origin)
        call avg%kill
        ! under automsk=nu the FSC is measured in the last refinement's nu envelope; PCG keeps the density support
        l_nu = .false.
        if( trim(self%params%automsk) == 'nu' ) &
            &call read_final_nu_envelope(self%state, self%params%box_crop, self%params%smpd_crop, nu_mask, nu_source, l_nu)
        if( l_nu )then
            call self%final_meas%measure(self%params, self%state, full_even, full_odd, nu_mask, 'nu_envelope', support=support, &
                &mask_source=nu_source%to_char())
        else
            if( trim(self%params%automsk) == 'nu' ) write(logfhandle,'(A)') log_item('FINAL MASK', 'state '// &
                &int2str(self%state)//': no nu envelope of the last refinement; the FSC is measured in the '// &
                &trim(support_origin)//' mask')
            call self%final_meas%measure(self%params, self%state, full_even, full_odd, support, support_origin)
        endif
        call full_even%kill
        call full_odd%kill
        call support%kill
        call nu_mask%kill
        call self%state_support_msk%kill_bimg
        if( final_window_on_mask(self%params%automsk, self%final_meas%has_support()) )then
            call self%final_meas%get_support(self%state_support_msk)
            self%l_state_support    = .true.
            self%state_support_kind = 'density'
        else
            self%l_state_support    = .false.
            self%state_support_kind = 'sphere'
        endif
        self%l_base_support_constrained = self%l_state_support
        self%base_support_kind = self%state_support_kind
        write(logfhandle,'(A)') log_item('FINAL PCG SUPPORT', 'state '//int2str(self%state)//', '// &
            &trim(self%state_support_kind)//' window for the base and regularized pairs')
        if( L_BENCH_GLOB ) self%bt%rt_final_measure = self%bt%rt_final_measure + toc(t_measure)
        call self%reduce_solve_state_pair(self%state, self%prior_free_even, self%prior_free_odd, self%n_even, self%n_odd, 'base', &
            &atm_even=self%atm_even, atm_odd=self%atm_odd)
        call del_file(final_raw_file(self%state,'even'))
        call del_file(final_raw_file(self%state,'odd'))
    end subroutine solve_final_pairs

    ! A final runs no NU filter: the NU references and cutoff map the last iteration left beside
    ! the state's maps would otherwise pass for the final's
    module subroutine remove_iteration_nu_products( self )
        class(rec3D_master), target, intent(inout) :: self
        type(string) :: stale(4)
        integer      :: i
        stale(1) = add2fbody(self%fname_vol,  MRC_EXT, NUFILT_SUFFIX)
        stale(2) = add2fbody(self%fname_even, MRC_EXT, NUFILT_SUFFIX)
        stale(3) = add2fbody(self%fname_odd,  MRC_EXT, NUFILT_SUFFIX)
        stale(4) = add2fbody(self%fname_vol,  MRC_EXT, NULOCRES_SUFFIX)
        do i = 1,size(stale)
            if( file_exists(stale(i)) ) call del_file(stale(i))
        enddo
    end subroutine remove_iteration_nu_products

    ! A bootstrap's regularized replay is windowed by the density envelope of the pair just solved on the
    ! sphere, built before that pair's FSC so that the same window masks it under automsk=density
    module subroutine bootstrap_replay_window( self )
        class(rec3D_master), target, intent(inout) :: self
        type(image)             :: avg
        integer(timer_int_kind) :: t_window
        real(dp)                :: rt_window
        if( .not. self%params%l_ml_reg .or. self%l_state_support ) return
        t_window = tic()
        call avg%copy(self%prior_free_even)
        call avg%add(self%prior_free_odd)
        call avg%mul(0.5)
        call self%lend_passes_device()
        call build_rec_density_support(self%params, self%state, avg, self%state_support_msk, 'current prior-free pair', self%nu_device)
        if( associated(self%gpu_pass) ) call self%gpu_pass%return_nu_filter(self%nu_device)
        call avg%kill
        self%l_state_support    = .true.
        self%state_support_kind = 'density'
        rt_window = real(toc(t_window),dp)
        if( L_BENCH_GLOB ) self%bt%rt_support = self%bt%rt_support + rt_window
        self%time_fsc_excluded = self%time_fsc_excluded + rt_window
    end subroutine bootstrap_replay_window

    ! The FSC of a spherical pair of this state corrected in the iteration's mask: the density window of the base
    ! solve, or at a bootstrap the envelope of the pair itself; under automsk=nu the previous iteration's envelope
    module subroutine correct_pair_fsc( self, even, odd )
        class(rec3D_master), target, intent(inout) :: self
        type(image),                 intent(in)    :: even, odd
        type(image_msk)         :: window
        type(image)             :: avg, envelope
        type(string)            :: source
        integer(timer_int_kind) :: t_correct
        logical                 :: l_envelope
        t_correct = tic()
        select case(trim(self%params%automsk))
            case('density','file')
                if( self%l_state_support )then
                    source = 'window of the base solve'
                    if( .not. self%sphere_replay ) source = 'envelope of this pair, the replay window'
                    call correct_iteration_fsc(self%hm_diag, even, odd, self%state, self%params%which_iter, 'density', &
                        &source%to_char(), density_window=self%state_support_msk)
                else
                    ! no replay to window: the envelope of this pair serves the FSC alone
                    call avg%copy(even)
                    call avg%add(odd)
                    call avg%mul(0.5)
                    call window%automask3D(self%params, avg, .false., lp_override=self%params%envmsklp, l_report=.false.)
                    call avg%kill
                    call correct_iteration_fsc(self%hm_diag, even, odd, self%state, self%params%which_iter, 'density', &
                        &'envelope of this pair', density_window=window)
                    call window%kill_bimg
                    call window%kill
                endif
            case('nu')
                call self%iteration_nu_envelope(envelope, l_envelope, source)
                if( l_envelope )then
                    call correct_iteration_fsc(self%hm_diag, even, odd, self%state, self%params%which_iter, 'nu', &
                        &source%to_char(), nu_envelope=envelope)
                else
                    call correct_iteration_fsc(self%hm_diag, even, odd, self%state, self%params%which_iter, 'nu', '')
                endif
                call envelope%kill
        end select
        call source%kill
        self%time_last_correct = real(toc(t_correct),dp)
        self%time_fsc_correct  = self%time_fsc_correct + self%time_last_correct
        if( L_BENCH_GLOB ) self%bt%rt_fsc_correct = self%bt%rt_fsc_correct + self%time_last_correct
    end subroutine correct_pair_fsc

    ! This state's nu envelope of the previous iteration, read before the NU step replaces it: the one the
    ! reference's recorded set holds, or one staged beside an unrecorded start volume. A recorded set with a
    ! missing or changed constituent stops the run.
    module subroutine iteration_nu_envelope( self, envelope, l_have, source )
        use simple_refine3D_provenance, only: refine3D_provenance, REFSET_OK, REFSET_LEGACY
        use simple_refine3D_fnames,     only: refine3D_startvol_fname
        use simple_file_digest,         only: file_digest
        class(rec3D_master), target, intent(inout) :: self
        type(image),                 intent(inout) :: envelope
        logical,                     intent(out)   :: l_have
        type(string),                intent(inout) :: source
        character(len=:), allocatable :: errmsg
        type(refine3D_provenance) :: record
        type(string)              :: anchor, fname, path, dir, recorded_fsc, staged
        character(len=STDLEN)     :: message
        character(len=24)         :: digest
        integer(int64)            :: recorded
        integer(timer_int_kind)   :: t_digest
        integer                   :: status
        logical                   :: l_support_verified
        l_have = .false.
        source = ''
        if( self%state > size(self%params%vols) ) return
        ! the parsed name may carry trailing blanks, which the record's name must not
        anchor = self%params%vols(self%state)%to_char()
        if( anchor%is_blank() ) return
        if( .not. file_exists(anchor) ) return
        fname = refine3D_nu_envmask_fname(self%state)
        if( L_BENCH_GLOB ) t_digest = tic()
        recorded = 0_int64
        call record%new(anchor, 'reference', message)
        status = record%validate_reference_set(recorded_fsc, l_support_verified, message)
        if( status == REFSET_OK )then
            if( record%contains_file(fname, recorded) )then
                dir = get_fpath(anchor)
                if( .not. dir%is_allocated() ) dir = './'
                path   = dir//fname
                source = basename(fname)//' recorded with '//basename(anchor)
                l_have = .true.
            endif
        else if( status == REFSET_LEGACY )then
            ! staging or the run's own start reconstruction left it beside the start volume
            staged = refine3D_startvol_fname(self%state)
            if( basename(anchor) == basename(staged) .or. &
                &basename(anchor) == basename(add2fbody(staged, MRC_EXT, '_local')) )then
                if( file_exists(fname) )then
                    path   = fname
                    source = basename(fname)//' staged with '//basename(anchor)
                    l_have = .true.
                endif
            endif
        else
            errmsg = 'reference integrity failure of '//anchor%to_char()//': '//trim(message)
            THROW_HARD(errmsg)
        endif
        call record%kill
        if( .not. l_have )then
            if( L_BENCH_GLOB ) self%bt%rt_refset_read = self%bt%rt_refset_read + toc(t_digest)
            return
        endif
        ! the file digest names the voxels the measurement used; a valid record has verified its own
        if( recorded == 0_int64 ) recorded = file_digest(path)
        if( L_BENCH_GLOB ) self%bt%rt_refset_read = self%bt%rt_refset_read + toc(t_digest)
        write(digest,'(I0)') recorded
        source = source//', digest '//trim(digest)
        call envelope%read_and_crop(path, self%params%smpd, self%params%box_crop, self%params%smpd_crop)
    end subroutine iteration_nu_envelope

    module subroutine write_distributed_diagnostics( self, job)
        class(rec3D_master), target, intent(inout) :: self
        type(distributed_half_job),  intent(in)    :: job
        type(string) :: fname
        integer      :: funit, i
        fname = 'reconstruct3D_rec_state'//int2str_pad(job%state,2)//'_'//trim(job%half)//'_'// &
            &trim(job%solve_kind)//'_diagnostics.txt'
        call fopen(funit, file=fname, status='replace', action='write')
        write(funit,'(A,A)')      'execution_mode=',        'distributed'
        write(funit,'(A,A)')      'compute_route=',         merge('GPU','CPU',job%used_device)
        write(funit,'(A,A)')      'solve_kind=',             trim(job%solve_kind)
        write(funit,'(A,L1)')     'half_pair_parallel=',     job%l_concurrent
        write(funit,'(A,I0)')     'threads_per_half=',       merge(self%rec_half_nthreads, self%rec_master_nthreads, job%l_concurrent)
        write(funit,'(A,I0)')     'nparts=',                self%params%nparts
        write(funit,'(A,I0)')     'nptcls=',                job%nptcls
        write(funit,'(A,I0)')     'requested_maxits=',      job%result%requested_maxits
        write(funit,'(A,ES14.6)') 'requested_rtol=',        merge(self%params%rtol_atm, self%params%rtol, trim(job%solve_kind) == 'atm')
        write(funit,'(A,I0)')     'iteration_count=',       job%result%iteration_count
        write(funit,'(A,A)')      'stop_reason=',           trim(job%result%stop_reason)
        write(funit,'(A,L1)')     'converged=',             job%result%converged
        write(funit,'(A,L1)')     'cold_restart_used=',     job%result%cold_restart_used
        if( job%result%cold_restart_used )then
            write(funit,'(A,I0)')     'restart_trigger_iteration=', job%result%restart_trigger_iteration
            write(funit,'(A,ES14.6)') 'restart_trigger_curvature=', job%result%restart_trigger_curvature
        endif
        write(funit,'(A,ES14.6)') 'initial_rel_resid_l2=',  job%result%initial_rel_residual
        write(funit,'(A,ES14.6)') 'final_rel_resid_l2=',    job%result%final_rel_residual
        write(funit,'(A,ES14.6)') 'final_rel_resid_m=',     job%result%final_rel_residual_m
        write(funit,'(A,I0)')     'final_rel_resid_m_iter=', job%result%final_rel_residual_m_iter
        write(funit,'(A,ES14.6)') 'final_rel_update=',      job%result%final_rel_update
        call write_closed_form_diagnostics(funit, job%result)
        write(funit,'(A,ES14.6)') 'rec_data_scale=',        job%recop%get_data_scale()
        write(funit,'(A,ES14.6)') 'rec_lambda_effective=',  job%recop%get_effective_lambda()
        if( job%l_ml_solve )then
            write(funit,'(A,I0)')     'ml_prior_nonzero_bins=',       job%prior_npositive
            write(funit,'(A,ES14.6)') 'ml_prior_positive_min=',       job%prior_positive_min
            write(funit,'(A,ES14.6)') 'ml_prior_positive_max=',       job%prior_positive_max
            write(funit,'(A,ES14.6)') 'ml_prior_to_data_khat_l1=',    job%prior_to_khat_l1
            write(funit,'(A,ES14.6)') 'ml_prior_to_data_khat_rms=',   job%prior_to_khat_rms
            write(funit,'(A,I0)')     'ml_prior_fsc_digest=',         job%prior_digest
        endif
        write(funit,'(A,F12.6)')  'raw_reduce_seconds=',    job%time_reduce
        write(funit,'(A,F12.6)')  'master_finalize_seconds=', job%time_finalize
        write(funit,'(A,F12.6)')  'solve_seconds=',         job%time_solve
        do i = 1, size(job%rel_res_hist)
            write(funit,'(A,I0,A,ES14.6)') 'iter', i, '_rel_resid_l2=', job%rel_res_hist(i)
            write(funit,'(A,I0,A,ES14.6)') 'iter', i, '_rel_update=', job%result%rel_update_history(i)
            if( job%result%preconditioned_residual_history(i) >= 0.0 )then
                write(funit,'(A,I0,A,ES14.6)') 'iter', i, '_preconditioned_resid=', &
                    &job%result%preconditioned_residual_history(i)
            endif
            write(funit,'(A,I0,A,F12.6)') 'iter', i, '_seconds=', job%result%iteration_seconds(i)
        enddo
        call job%recop%report_finalize_profile(funit)
        call job%recop%report_profile(job%result%iteration_count, funit)
        call fclose(funit)
        call fname%kill
    end subroutine write_distributed_diagnostics

    ! The resolution document's name: an explicit outfile, else the state name tagged with which_iter.
    function resolve_rec_fsc_txt_fname( params, cline, state ) result( fname )
        class(parameters), intent(in) :: params
        class(cmdline),    intent(in) :: cline
        integer,           intent(in) :: state
        type(string) :: fname, ext
        if( cline%defined('outfile') )then
            fname = params%outfile
            ext   = fname2ext(fname)
            select case(ext%to_char())
                case('txt','simple')
                    fname = get_fbody(fname, ext)
            end select
            fname = fname//'_STATE'//int2str_pad(state,2)
            call ext%kill
        else if( cline%defined('which_iter') )then
            fname = refine3D_resolution_txt_fbody(state, params%which_iter)
        else
            fname = refine3D_resolution_txt_fbody(state)
        endif
    end function resolve_rec_fsc_txt_fname

    ! fsc_mask and what follows it: an iteration's mask-corrected FSC, the direct and reported FSC=0.143
    ! resolutions of its spherical pair (A) and the correction's seconds
    subroutine write_output_diagnostics( state, execution_mode, map_time, fsc_time, nu_filter_time, &
        &fsc_mask, raw_res0143, res0143, correction_time )
        integer,                    intent(in) :: state
        character(len=*),           intent(in) :: execution_mode
        real(dp),                   intent(in) :: map_time, fsc_time
        real(dp),         optional, intent(in) :: nu_filter_time
        character(len=*), optional, intent(in) :: fsc_mask
        real,             optional, intent(in) :: raw_res0143, res0143
        real(dp),         optional, intent(in) :: correction_time
        type(string) :: fname
        integer      :: funit
        fname = 'reconstruct3D_rec_state'//int2str_pad(state,2)//'_output_diagnostics.txt'
        call fopen(funit, file=fname, status='replace', action='write')
        write(funit,'(A,A)')     'execution_mode=', trim(execution_mode)
        write(funit,'(A,F12.6)') 'halfmap_merged_output_seconds=', map_time
        write(funit,'(A,F12.6)') 'fsc_cfar_summary_seconds=', fsc_time
        if( present(nu_filter_time) ) write(funit,'(A,F12.6)') 'nu_filter_seconds=', nu_filter_time
        if( present(fsc_mask) )then
            write(funit,'(A,A)') 'fsc_mask=', trim(fsc_mask)
            if( present(raw_res0143) )     write(funit,'(A,F12.6)') 'direct_fsc0143_A=', raw_res0143
            if( present(res0143) )         write(funit,'(A,F12.6)') 'reported_fsc0143_A=', res0143
            if( present(correction_time) ) write(funit,'(A,F12.6)') 'fsc_mask_correction_seconds=', correction_time
        endif
        call fclose(funit)
        call fname%kill
    end subroutine write_output_diagnostics

end submodule simple_rec3D_master_products
