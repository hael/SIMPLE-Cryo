!@descr: assembly-owned nonuniform (NU) filtering of one state's half-map pair
! Run by the reconstruction master: bank from the base pair with the ML pair as optional
! auxiliary member (setup_nu_dmats), _nu_filt references, _nu_locres, and the handoff
! (finest bank member).
module simple_nu_state_filter
use simple_core_module_api
use simple_image,        only: image
use simple_parameters,   only: parameters
use simple_string_utils, only: fmt_dec, log_item
use simple_nu_filter,    only: setup_nu_dmats, optimize_nu_cutoff_finds, nu_filter_vols, &
    &cleanup_nu_filter, print_nu_filtmap_lowpass_stats, analyze_filtmap_neighbor_continuity, &
    &NU_DEV_OUTPUT, get_nu_filtmap_finest_selected_lp, NU_ALIGN_LP_MIN_POPULATED_PCT, &
    &get_nu_filter_bank_finest_lp, write_nu_local_resolution_map, get_nu_local_resolution_map, get_nu_filter_timings, nu_filtered_halves
implicit none

public :: prepare_nu_reference_envelope, soften_envelope
public :: nonuniform_filter_state, nu_state_filter_timings, nu_aux_member
private
#include "simple_local_flags.inc"

type nu_state_filter_timings
    real(dp) :: filter       = 0.
    real(dp) :: envmask      = 0. ! evidence estimation, taper and writing the applied envelope
    ! the filter's own split (simple_nu_filter, get_nu_filter_timings)
    real(dp) :: filtering    = 0.
    real(dp) :: objective    = 0.
    real(dp) :: optimise     = 0.
    real(dp) :: opt_levels   = 0. ! of optimise: the level smoothings and comparisons
    real(dp) :: opt_potts    = 0. ! of optimise: the ordered-label Potts sweeps
    real(dp) :: compose      = 0.
    ! the envelope's split (prepare_nu_reference_envelope)
    real(dp) :: env_automask = 0. ! the pair's average and its automask3D
    real(dp) :: env_segment  = 0. ! the evidence segmentation
    real(dp) :: env_grow     = 0. ! components, growth and soft edge of the evidence mask
    real(dp) :: env_write    = 0. ! the taper and the write
end type nu_state_filter_timings

contains

    ! The ML-regularized pair is offered as the auxiliary member whenever ml_reg=yes;
    ! setup_nu_dmats decides whether it joins the bank.
    pure logical function nu_aux_member( params ) result( l_use_aux )
        class(parameters), intent(in) :: params
        l_use_aux = params%l_ml_reg
    end function nu_aux_member

    ! Taper the optimised cutoffs with the density window, the current pair's evidence envelope or the focus mask.
    ! In density mode the caller supplies the published PCG window when available. In evidence mode
    ! only the prior-free pair's actual window can calibrate the solvent null. The focus mask (file) writes nothing.
    subroutine prepare_nu_reference_envelope( params, even, odd, fname, density_window, timings, device )
        use simple_defs_nu_filter,   only: NU_ENV_MIN_COMPONENT_FRACTION, NU_ENV_GROW_A, NU_ENV_EDGE_A
        use simple_image_msk,        only: image_msk, read_mskfile
        use simple_nu_filter,        only: segment_nu_evidence, taper_nu_cutoffs
        use simple_nu_filter_device, only: nu_filter_device
        class(parameters),                       intent(in)    :: params
        class(image),                            intent(in)    :: even, odd
        class(string),                           intent(in)    :: fname
        class(image),                  optional, intent(in)    :: density_window
        type(nu_state_filter_timings), optional, intent(inout) :: timings
        class(nu_filter_device),       optional, intent(inout) :: device ! the envelopes' growth, edge and filled holes on the GPU
        logical, allocatable :: signal(:,:,:)
        type(image_msk)         :: density, envelope
        type(image)             :: average, core, dilated
        type(image)             :: focus ! the focus mask on the filter's grid
        logical                 :: valid
        integer                 :: components, kept, binwidth, edge
        real                    :: smpd
        integer(timer_int_kind) :: t_step
        logical                 :: l_time
        l_time = L_BENCH_GLOB .and. present(timings)
        if( params%automsk == 'file' )then
            call read_mskfile(params%mskfile, params%box, params%smpd, params%mskdiam, even%get_box(), even%get_smpd(), &
                &focus, 'NU cutoff taper')
            call taper_nu_cutoffs(focus)
            call focus%kill
            return
        endif
        if( params%automsk == 'density' .and. present(density_window) )then
            call taper_nu_cutoffs(density_window)
            return
        endif
        smpd = even%get_smpd()
        if( l_time ) t_step = tic()
        call average%copy(even)
        call average%add(odd)
        call average%mul(0.5)
        call density%automask3D_field(params, average, .false., binwidth, edge, lp_override=params%envmsklp, l_report=.false.)
        if( present(density_window) )then
            call core%copy(density)
            call soften_envelope(density, .false., binwidth, edge, device, dilated)
        else
            call soften_envelope(density, .false., binwidth, edge, device)
        endif
        call average%kill
        if( l_time ) timings%env_automask = timings%env_automask + toc(t_step)
        if( params%automsk == 'density' )then
            call apply_and_write(density, ' from spherical bootstrap density', .true.)
            call density%kill_bimg
            return
        endif
        if( l_time ) t_step = tic()
        call segment_nu_evidence(even, odd, params%nu_msk_sig, params%amsklp, density, core, dilated, signal, valid, density_window)
        call core%kill
        call dilated%kill
        if( l_time ) timings%env_segment = timings%env_segment + toc(t_step)
        if( valid )then
            if( l_time ) t_step = tic()
            call envelope%components_from_lmask(signal, smpd, NU_ENV_MIN_COMPONENT_FRACTION, components, kept)
            if( kept > 0 ) call soften_envelope(envelope, .true., max(1,nint(NU_ENV_GROW_A/smpd)), &
                &max(1,nint(NU_ENV_EDGE_A/smpd)), device)
            if( l_time ) timings%env_grow = timings%env_grow + toc(t_step)
            valid = kept > 0
        endif
        if( valid )then
            call apply_and_write(envelope, ' from half-map evidence', .false.)
        else
            call apply_and_write(density, ' from density (insufficient NU evidence)', .true.)
        endif
        call density%kill_bimg
        call envelope%kill_bimg

    contains

        ! l_report: the envelope is not the one the mode asks for (automsk=density's window, automsk=nu's evidence)
        subroutine apply_and_write( mask, source, l_report )
            class(image),     intent(inout) :: mask
            character(len=*), intent(in)    :: source
            logical,          intent(in)    :: l_report
            integer(timer_int_kind) :: t_write
            if( l_time ) t_write = tic()
            call taper_nu_cutoffs(mask)
            call mask%write(fname, del_if_exists=.true.)
            call wait_for_closure(fname)
            if( l_time ) timings%env_write = timings%env_write + toc(t_write)
            if( l_report ) write(logfhandle,'(A)') log_item('NU CUTOFF ENVELOPE', fname%to_char()//source)
        end subroutine apply_and_write

    end subroutine prepare_nu_reference_envelope

    ! A binary field's passes into an envelope (its holes filled when asked, the growth, the soft edge): on the
    ! filter's device when one is given, whose result is the mask's own to the bit, else, or when the device's reach
    ! does not settle, by the mask itself. dilated takes the grown field before its edge
    subroutine soften_envelope( mask, l_fill_holes, binwidth, edge, device, dilated )
        use simple_image_bin,        only: cos_edge_weights
        use simple_image_msk,        only: image_msk
        use simple_nu_filter_device, only: nu_filter_device, NU_SOFTEN_UNSETTLED
        class(image_msk),                  intent(inout) :: mask
        logical,                           intent(in)    :: l_fill_holes
        integer,                           intent(in)    :: binwidth, edge
        class(nu_filter_device), optional, intent(inout) :: device
        class(image),            optional, intent(inout) :: dilated
        character(len=:), allocatable :: message
        integer,          allocatable :: field(:,:,:)
        real,             allocatable :: soft(:,:,:)
        integer :: status
        if( present(device) )then
            call mask%get_imat(field)
            allocate(soft(size(field,1),size(field,2),size(field,3)))
            if( l_fill_holes .and. field(1,1,1) > 0 ) THROW_WARN('foreground touches the corner, holes not filled; soften_envelope')
            call device%soften(field > 0, l_fill_holes, binwidth, edge, cos_edge_weights(edge), soft, status, message)
            if( status == 0 )then
                call mask%take_softened(soft)
                if( present(dilated) )then
                    call dilated%new(mask%get_ldim(), mask%get_smpd())
                    call dilated%set_rmat(merge(1., 0., soft >= 1.), .false.)
                endif
                return
            endif
            if( status /= NU_SOFTEN_UNSETTLED ) THROW_HARD('the envelope''s passes on the device: '//message)
            write(logfhandle,'(A)') log_item('NU ENVELOPE', 'the passes run on the host: '//message)
        endif
        call mask%soften(l_fill_holes, binwidth, edge, dilated)
    end subroutine soften_envelope

    ! NU competition for one state on the base pair; the base and ML pairs are both killed here, the ML pair
    ! offered to the bank only when l_use_aux. res0143 caps the bank and is the auxiliary's resolution;
    ! align_lp = finest bank member.
    subroutine nonuniform_filter_state( params, state, vol_base_even, vol_base_odd, &
        &vol_aux_even, vol_aux_odd, l_use_aux, res0143, volname, eonames, align_lp, timings, density_window, device, &
        &kept_even, kept_odd, writer )
        use simple_nu_filter_device, only: nu_filter_device
        use simple_gpu_array_device, only: gpu_array
        use simple_refine3D_fnames,  only: refine3D_nu_envmask_fname
        use simple_vol_pproc_policy, only: state_envelope_fname
        use simple_volume_writer,    only: volume_writer
        class(parameters),                       intent(in)    :: params
        integer,                                 intent(in)    :: state
        type(image),                             intent(inout) :: vol_base_even, vol_base_odd
        type(image),                             intent(inout) :: vol_aux_even, vol_aux_odd
        logical,                                 intent(in)    :: l_use_aux
        real,                                    intent(in)    :: res0143
        class(string),                           intent(in)    :: volname, eonames(2)
        real,                                    intent(out)   :: align_lp
        type(nu_state_filter_timings), optional, intent(inout) :: timings
        class(image),                  optional, intent(in)    :: density_window
        class(nu_filter_device),       optional, intent(inout) :: device              ! the bank, labels and composition on the GPU
        class(gpu_array),              optional, intent(in)    :: kept_even, kept_odd ! the base pair, on the GPU already
        class(volume_writer),          optional, intent(inout) :: writer              ! takes the maps beside the caller's work, who joins it
        type(image), allocatable :: nu_aux_even(:), nu_aux_odd(:)
        type(image)              :: vol_even_nu, vol_odd_nu
        type(nu_filtered_halves) :: filtered
        type(string)             :: envelope_name
        integer(timer_int_kind)  :: t_filter, t_envmask
        align_lp = 0.
        if( L_BENCH_GLOB ) t_filter = tic()
        ! candidate bank from the base pair (the static ladder cut at
        ! fsc/NU_BANK_FSC_HEADROOM); the ML pair carries its FSC=0.143
        ! resolution and joins beside the finest rung once that is at or
        ! beyond it (setup_nu_dmats, one rule for every workflow)
        if( l_use_aux )then
            allocate(nu_aux_even(1), nu_aux_odd(1))
            call nu_aux_even(1)%copy(vol_aux_even)
            call nu_aux_odd(1)%copy(vol_aux_odd)
            if( present(device) )then
                call setup_nu_dmats(vol_base_even, vol_base_odd, params%mskdiam, [res0143], &
                    &nu_aux_even, nu_aux_odd, fsc_res=res0143, device=device, kept_even=kept_even, kept_odd=kept_odd)
            else
                call setup_nu_dmats(vol_base_even, vol_base_odd, params%mskdiam, [res0143], &
                    &nu_aux_even, nu_aux_odd, fsc_res=res0143, filtered=filtered)
            endif
        else
            if( present(device) )then
                call setup_nu_dmats(vol_base_even, vol_base_odd, params%mskdiam, [real ::], &
                    &fsc_res=res0143, device=device, kept_even=kept_even, kept_odd=kept_odd)
            else
                call setup_nu_dmats(vol_base_even, vol_base_odd, params%mskdiam, [real ::], &
                    &fsc_res=res0143, filtered=filtered)
            endif
        endif
        ! the auxiliary inputs are copied into the bank; release them
        call cleanup_nu_aux_images()
        call vol_aux_even%kill
        call vol_aux_odd%kill
        call optimize_nu_cutoff_finds(device)
        if( params%automsk == 'density' .or. params%automsk == 'nu' .or. params%automsk == 'file' )then
            if( L_BENCH_GLOB .and. present(timings) ) t_envmask = tic()
            if( params%automsk == 'density' )then
                envelope_name = state_envelope_fname(state)
            else
                envelope_name = refine3D_nu_envmask_fname(state)
            endif
            call prepare_nu_reference_envelope(params, vol_base_even, vol_base_odd, envelope_name, density_window, timings, &
                &device)
            if( L_BENCH_GLOB .and. present(timings) ) timings%envmask = timings%envmask + toc(t_envmask)
        endif
        ! composed from the candidates the bank kept, not filtered again
        if( present(device) )then
            call nu_filter_vols(vol_even_nu, vol_odd_nu, vol_base_even, vol_base_odd, device=device)
        else
            call nu_filter_vols(vol_even_nu, vol_odd_nu, vol_base_even, vol_base_odd, filtered)
        endif
        call filtered%kill
        call vol_base_even%kill
        call vol_base_odd%kill
        call print_nu_filtmap_lowpass_stats()
        if( NU_DEV_OUTPUT .and. params%part == 1 ) call analyze_filtmap_neighbor_continuity()
        call write_nonuniform_outputs()
        call record_nu_alignment_lowpass_limit()
        call vol_even_nu%kill
        call vol_odd_nu%kill
        if( L_BENCH_GLOB .and. present(timings) ) call add_filter_split()
        call cleanup_nu_filter()
        if( L_BENCH_GLOB .and. present(timings) ) timings%filter = timings%filter + toc(t_filter)

    contains

        subroutine add_filter_split()
            real(dp) :: filtering, objective, optimise, compose, opt_levels, opt_potts
            call get_nu_filter_timings(filtering, objective, optimise, compose, opt_levels, opt_potts)
            timings%filtering  = timings%filtering  + filtering
            timings%objective  = timings%objective  + objective
            timings%optimise   = timings%optimise   + optimise
            timings%opt_levels = timings%opt_levels + opt_levels
            timings%opt_potts  = timings%opt_potts  + opt_potts
            timings%compose   = timings%compose   + compose
        end subroutine add_filter_split

        subroutine write_nonuniform_outputs()
            type(string) :: eonames_nu(2), volname_nu, locres_name
            type(image)  :: resmap
            eonames_nu(1) = add2fbody(eonames(1), MRC_EXT, NUFILT_SUFFIX)
            eonames_nu(2) = add2fbody(eonames(2), MRC_EXT, NUFILT_SUFFIX)
            volname_nu    = add2fbody(volname,    MRC_EXT, NUFILT_SUFFIX)
            locres_name   = add2fbody(volname,    MRC_EXT, NULOCRES_SUFFIX)
            if( present(writer) )then
                call writer%write(vol_even_nu, eonames_nu(1))
                call writer%write(vol_odd_nu, eonames_nu(2))
            else
                call vol_even_nu%write(eonames_nu(1), del_if_exists=.true.)
                call vol_odd_nu%write(eonames_nu(2), del_if_exists=.true.)
            endif
            call vol_even_nu%add(vol_odd_nu)
            call vol_even_nu%mul(0.5)
            if( present(writer) )then
                call writer%write(vol_even_nu, volname_nu)
                call get_nu_local_resolution_map(resmap)
                call writer%write(resmap, locres_name)
                call resmap%kill
            else
                call vol_even_nu%write(volname_nu, del_if_exists=.true.)
                call write_nu_local_resolution_map(locres_name)
                call wait_for_closure(volname_nu)
                call wait_for_closure(locres_name)
            endif
            call eonames_nu(1)%kill
            call eonames_nu(2)%kill
            call volname_nu%kill
            call locres_name%kill
        end subroutine write_nonuniform_outputs

        subroutine record_nu_alignment_lowpass_limit()
            character(len=:), allocatable :: label
            real :: raw_lp, populated_lp
            ! handoff = finest bank member, independent of which labels won voxels; the population statistics
            ! are diagnostics
            align_lp     = get_nu_filter_bank_finest_lp()
            raw_lp       = get_nu_filtmap_finest_selected_lp(min_assigned_pct=0.)
            populated_lp = get_nu_filtmap_finest_selected_lp(min_assigned_pct=NU_ALIGN_LP_MIN_POPULATED_PCT)
            if( params%part == 1 )then
                label = 'NU HANDOFF'
                if( params%nstates > 1 ) label = 'NU HANDOFF (STATE '//int2str(state)//')'
                write(logfhandle,'(A)') log_item(label, fmt_dec(align_lp, 2)//' A (finest bank member; finest label '//&
                    &'with 1% of the voxels '//fmt_dec(populated_lp, 2)//' A, raw finest label '//fmt_dec(raw_lp, 2)//' A)')
            endif
        end subroutine record_nu_alignment_lowpass_limit

        subroutine cleanup_nu_aux_images()
            integer :: i
            if( allocated(nu_aux_even) )then
                do i = 1, size(nu_aux_even)
                    call nu_aux_even(i)%kill
                enddo
                deallocate(nu_aux_even)
            endif
            if( allocated(nu_aux_odd) )then
                do i = 1, size(nu_aux_odd)
                    call nu_aux_odd(i)%kill
                enddo
                deallocate(nu_aux_odd)
            endif
        end subroutine cleanup_nu_aux_images

    end subroutine nonuniform_filter_state

end module simple_nu_state_filter
