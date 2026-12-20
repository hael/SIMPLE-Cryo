!@descr: the master step's reference on saved iterations: the host's model cube, FSC, cFAR, mask-corrected FSC, PCG operator finalize and NU stages against the double-precision reference, and the reference's planted errors
! A fixture directory holds one iteration of one state as the master saw it (params.txt and the volumes and raw
! files it names). Each step's host result in single precision is compared with the reference; suite=plants runs
! the reference with each planted error and requires the comparison to fail.
submodule (simple_commanders_test_highlevel) simple_commanders_test_highlevel_masterref
use simple_test_gate,               only: test_gate
use simple_test_master_ref_fixture, only: ref_spectrum, ref_pad_cube, ref_fsc, ref_cfar, ref_phase_rand_fsc, &
    &ref_rec_fold_rhs, ref_rec_deapod, ref_rec_density, ref_rec_khat, ref_rec_ml_prior, ref_cube_rounding_bound, &
    &rel_rms, rel_rms_c, max_abs_diff, REF_PLANT_NONE, REF_PLANT_CUBE_CENTRE, REF_PLANT_FSC_SHELL, &
    &REF_PLANT_PRECOND_HALF, REF_PLANT_COMPOSE_LABEL, REF_PLANT_TENT_WIDTH, REF_PLANT_PHASE_ONSET, REF_PLANT_POTTS_COLOUR
implicit none
#include "simple_local_flags.inc"

! the reference's bound against the host's single precision: the relative rms of a volume or array, and the largest
! absolute difference of an FSC curve or cFAR
real, parameter :: MASTER_REF_TOL = 1.e-6

type :: masterref_fixture
    character(len=1024) :: dir = ''
    integer             :: box = 0, state = 1, which_iter = 0
    real                :: smpd = 0., mskdiam = 0., msk_crop = 0., res0143 = 0., tau = 1., hp = 0.
    logical             :: l_ml = .false.
end type masterref_fixture

contains

    ! simple_test_exec test=master_step_reference dir=<fixture> [suite=all|cube|fsc|finalize|nu|plants] [nthr=<n>]
    module subroutine exec_test_master_step_reference( self, cline )
        use simple_ui, only: make_ui
        class(commander_test_master_step_reference), intent(inout) :: self
        class(cmdline),                              intent(inout) :: cline
        class(parameters), allocatable :: params
        type(masterref_fixture) :: fx
        type(test_gate)         :: gate
        type(string)            :: cwd
        character(len=:), allocatable :: suite
        logical :: all_ok
        call make_ui
        call simple_getcwd(cwd)
        allocate(params)
        call params%new(cline)
        suite = 'all'
        if( cline%defined('suite') ) suite = trim(params%suite)
        if( .not. cline%defined('dir') ) THROW_HARD('dir= names the fixture directory; master_step_reference')
        fx%dir = params%dir%to_char()
        deallocate(params)
        call read_fixture_params(fx)
        call gate%new(filepath(cwd, 'metrics.tsv'))
        select case(suite)
            case('all')
                call check_cube(fx, gate, REF_PLANT_NONE)
                call check_fsc(fx, gate, REF_PLANT_NONE)
                call check_finalize(fx, gate, REF_PLANT_NONE)
                call check_nu(fx, gate, REF_PLANT_NONE)
                call check_nu_device(fx, gate, REF_PLANT_NONE)
            case('cube')
                call check_cube(fx, gate, REF_PLANT_NONE)
            case('fsc')
                call check_fsc(fx, gate, REF_PLANT_NONE)
            case('finalize')
                call check_finalize(fx, gate, REF_PLANT_NONE)
            case('nu')
                call check_nu(fx, gate, REF_PLANT_NONE)
                call check_nu_device(fx, gate, REF_PLANT_NONE)
            case('plants')
                call check_cube(fx, gate, REF_PLANT_CUBE_CENTRE)
                call check_fsc(fx, gate, REF_PLANT_FSC_SHELL)
                call check_fsc(fx, gate, REF_PLANT_PHASE_ONSET)
                call check_finalize(fx, gate, REF_PLANT_PRECOND_HALF)
                call check_nu(fx, gate, REF_PLANT_TENT_WIDTH)
                call check_nu(fx, gate, REF_PLANT_COMPOSE_LABEL)
                call check_nu_device(fx, gate, REF_PLANT_COMPOSE_LABEL)
                call check_nu_device(fx, gate, REF_PLANT_POTTS_COLOUR)
            case DEFAULT
                THROW_HARD('unknown suite='//suite//'; master_step_reference')
        end select
        all_ok = gate%passed()
        call gate%kill
        if( all_ok )then
            write(logfhandle,'(a)') 'PASS: the host steps agree with the double-precision reference'
            call simple_end('**** SIMPLE_TEST_MASTER_STEP_REFERENCE NORMAL STOP ****')
        else
            THROW_HARD('TEST_MASTER_STEP_REFERENCE FAILED')
        endif
    end subroutine exec_test_master_step_reference

    ! params.txt: one "key value" a line (box smpd mskdiam msk_crop state which_iter res0143 tau hp ml)
    subroutine read_fixture_params( fx )
        type(masterref_fixture), intent(inout) :: fx
        character(len=64)  :: key
        character(len=256) :: val
        integer            :: funit, ios
        open(newunit=funit, file=trim(fx%dir)//'/params.txt', status='old', action='read', iostat=ios)
        if( ios /= 0 ) THROW_HARD('no params.txt in the fixture '//trim(fx%dir))
        do
            read(funit,*,iostat=ios) key, val
            if( ios /= 0 ) exit
            select case(trim(key))
                case('box');        read(val,*) fx%box
                case('smpd');       read(val,*) fx%smpd
                case('mskdiam');    read(val,*) fx%mskdiam
                case('msk_crop');   read(val,*) fx%msk_crop
                case('state');      read(val,*) fx%state
                case('which_iter'); read(val,*) fx%which_iter
                case('res0143');    read(val,*) fx%res0143
                case('tau');        read(val,*) fx%tau
                case('hp');         read(val,*) fx%hp
                case('ml');         fx%l_ml = trim(val) == 'yes'
            end select
        end do
        close(funit)
        if( fx%box < 2 .or. fx%smpd <= 0. ) THROW_HARD('params.txt names no box and smpd; '//trim(fx%dir))
    end subroutine read_fixture_params

    logical function fixture_has( fx, fname )
        type(masterref_fixture), intent(in) :: fx
        character(len=*),        intent(in) :: fname
        inquire(file=trim(fx%dir)//'/'//fname, exist=fixture_has)
    end function fixture_has

    ! a fixture volume at the fixture's box, in real space
    subroutine read_vol( fx, fname, img )
        use simple_image, only: image
        type(masterref_fixture), intent(in)    :: fx
        character(len=*),        intent(in)    :: fname
        type(image),             intent(inout) :: img
        call img%new([fx%box,fx%box,fx%box], fx%smpd)
        call img%read(string(trim(fx%dir)//'/'//fname))
    end subroutine read_vol

    ! a comparison held to the reference's bound, or under a plant required to break it
    ! as judge, against the bound tol
    subroutine judge_tol( gate, name, val, tol, plant )
        type(test_gate),  intent(inout) :: gate
        character(len=*), intent(in)    :: name
        real(dp),         intent(in)    :: val
        real,             intent(in)    :: tol
        integer,          intent(in)    :: plant
        if( plant == REF_PLANT_NONE )then
            call gate%metric(name, real(val), tol, val <= real(tol,dp), upper=.true.)
        else
            call gate%check('plant caught: '//name, val > real(tol,dp))
        endif
    end subroutine judge_tol

    subroutine judge( gate, name, val, plant )
        type(test_gate),  intent(inout) :: gate
        character(len=*), intent(in)    :: name
        real(dp),         intent(in)    :: val
        integer,          intent(in)    :: plant
        if( plant == REF_PLANT_NONE )then
            call gate%metric(name, real(val), MASTER_REF_TOL, val <= real(MASTER_REF_TOL,dp), upper=.true.)
        else
            call gate%check('plant caught: '//name, val > real(MASTER_REF_TOL,dp))
        endif
    end subroutine judge

    ! ---------------------------------------------------------------- the model's cube

    subroutine check_cube( fx, gate, plant )
        use simple_image,     only: image
        use simple_projector, only: projector
        type(masterref_fixture), intent(in)    :: fx
        type(test_gate),         intent(inout) :: gate
        integer,                 intent(in)    :: plant
        type(image)     :: vol
        type(projector) :: pad
        complex(dp), allocatable :: cube(:,:,:)
        real,        allocatable :: v(:,:,:)
        if( .not. fixture_has(fx, 'model.mrc') ) THROW_HARD('the fixture holds no model.mrc')
        call read_vol(fx, 'model.mrc', vol)
        v = vol%get_rmat()
        call pad%new([2*fx%box,2*fx%box,2*fx%box], fx%smpd)
        call vol%pad_fft(pad)
        call pad%expand_cmat()
        call ref_pad_cube(v, cube, plant)
        if( any(lbound(pad%cmat_exp) /= lbound(cube)) .or. any(ubound(pad%cmat_exp) /= ubound(cube)) ) &
            &THROW_HARD('the expanded cube and the reference differ in shape')
        call judge(gate, 'cube relative rms', rel_rms_c(pad%cmat_exp, cube), plant)
        call pad%kill_expanded
        call pad%kill
        call vol%kill
        call check_device_cube(v, cube, gate, plant)
    end subroutine check_cube

    ! the cube the projector's device builds on the card from the same volume, where this build and node have one
    subroutine check_device_cube( v, ref, gate, plant )
        use simple_compute_route,            only: gpu_route_built
        use simple_gpu_device,               only: gpu_device, gpu_session
        use simple_gpu_traffic,              only: gpu_traffic
        use simple_projector_device,         only: projector_device, PROJECTOR_DEVICE_TILE_BYTES
        use simple_projector_device_factory, only: make_projector_device
        real,            intent(in)    :: v(:,:,:)
        complex(dp),     intent(in)    :: ref(:,:,:)
        type(test_gate), intent(inout) :: gate
        integer,         intent(in)    :: plant
        class(projector_device), allocatable :: device
        complex,                 allocatable :: cube(:,:,:)
        character(len=:),        allocatable :: message
        type(gpu_device) :: gpu
        type(gpu_traffic), target :: traffic
        type(gpu_session), target :: session
        real    :: tol
        integer :: status
        if( .not. gpu_route_built() )then
            write(logfhandle,'(A)') '>>> device cube: skipped, built without MLX'
            return
        endif
        call gpu%new
        if( .not. (gpu%is_usable() .and. gpu%has_kernels()) )then
            write(logfhandle,'(A)') '>>> device cube: skipped, '//gpu%why_not()
            call gpu%kill
            return
        endif
        call traffic%new
        call session%new(status, message)
        if( status == 0 ) call make_projector_device(KBWINSZ, KBALPHA, PROJECTOR_DEVICE_TILE_BYTES, &
            &gpu%largest_buffer_bytes(), traffic, device, status, message)
        if( status == 0 ) call device%expanded_cube(v, 2*size(v,1), KBWINSZ, cube, status, message)
        call gate%check('the projector''s device builds the cube: '//message, status == 0)
        if( status == 0 )then
            ! the card's single-precision transform of the padded volume against the reference's
            tol = real(ref_cube_rounding_bound(2*size(v,1)))
            call judge_tol(gate, 'device cube relative rms', rel_rms_c(cube, ref), tol, plant)
        endif
        if( allocated(device) )then
            call device%kill
            deallocate(device)
        endif
        call session%kill
        call traffic%kill
        call gpu%kill
    end subroutine check_device_cube

    ! ---------------------------------------------------------------- FSC, cFAR, corrected FSC

    subroutine check_fsc( fx, gate, plant )
        use simple_image,               only: image
        use simple_halfmap_diagnostics, only: evaluate_halfmap_pair, halfmap_diagnostics_result
        use simple_fsc,                 only: phase_rand_fsc
        use simple_defs_fsc,            only: FSC_PHASE_SEED
        type(masterref_fixture), intent(in)    :: fx
        type(test_gate),         intent(inout) :: gate
        integer,                 intent(in)    :: plant
        type(image)                      :: e, o, msk, e_ft, o_ft
        type(halfmap_diagnostics_result) :: diag
        complex(dp), allocatable :: fe(:,:,:), fo(:,:,:)
        real(dp),    allocatable :: rfsc(:), ru(:), rt(:), rn(:), rc(:)
        real,        allocatable :: hfsc(:), hft(:), hfn(:), hfu(:), rm_e(:,:,:), rm_o(:,:,:), rm_m(:,:,:)
        real,        allocatable :: dirs(:,:), hcones(:,:)
        real(dp),    allocatable :: rcones(:,:)
        integer,     allocatable :: rcounts(:,:), hcounts(:,:)
        integer(int64) :: seed
        integer        :: n, onset, ronset, status
        logical        :: warn
        real(dp)       :: rcfar
        n = fx%box/2
        call read_vol(fx, 'fsc_e.mrc', e)
        call read_vol(fx, 'fsc_o.mrc', o)
        rm_e = e%get_rmat()
        rm_o = o%get_rmat()
        call evaluate_halfmap_pair(fx%state, e, o, diag, 'sphere', with_cfar=.true.)
        fe = ref_spectrum(rm_e)
        fo = ref_spectrum(rm_o)
        allocate(rfsc(n))
        call ref_fsc(fe, fo, rfsc, plant)
        if( plant == REF_PLANT_NONE .or. plant == REF_PLANT_FSC_SHELL ) &
            &call judge(gate, 'direct FSC largest difference', max_abs_diff(diag%fsc(1:n), rfsc), plant)
        if( plant == REF_PLANT_NONE )then
            ! cFAR sums each cone's curve up to its first fall to 0.143, so a value within rounding of the threshold
            ! moves a whole shell's term: the curves are judged, cFAR is reported beside them
            call ref_cfar(fe, fo, n, dirs, rcones, rcounts, rcfar)
            allocate(hcones(n,size(dirs,2)), hcounts(n,size(dirs,2)))
            call e_ft%copy(e)
            call o_ft%copy(o)
            call e_ft%fft()
            call o_ft%fft()
            call e_ft%conical_fsc(o_ft, dirs, 20., 1, hcones, hcounts)
            call gate%check('conical FSC voxel counts the same', all(hcounts == rcounts))
            call judge(gate, 'conical FSC largest difference', maxval(abs(real(hcones,dp) - rcones)), plant)
            call gate%report('cFAR difference', real(abs(real(diag%cfar,dp) - rcfar)))
            call e_ft%kill
            call o_ft%kill
        endif
        deallocate(fe, fo)
        if( .not. fixture_has(fx, 'fsc_mask.mrc') )then
            call gate%report('mask-corrected FSC not judged (no fsc_mask.mrc)', 0.)
            return
        endif
        if( plant /= REF_PLANT_NONE .and. plant /= REF_PLANT_PHASE_ONSET ) return
        call read_vol(fx, 'fsc_mask.mrc', msk)
        rm_m = msk%get_rmat()
        seed = int(FSC_PHASE_SEED, int64) + int(fx%which_iter, int64)
        call phase_rand_fsc(e, o, msk, fx%state, seed, n, hfsc, hft, hfn, hfu, onset, status, warn)
        allocate(ru(n), rt(n), rn(n), rc(n))
        call ref_phase_rand_fsc(rm_e, rm_o, rm_m, fx%smpd, fx%state, seed, ru, rt, rn, rc, ronset, plant)
        call gate%check('phase randomization onset the same', onset == ronset)
        if( plant == REF_PLANT_NONE )then
            call judge(gate, 'unmasked FSC largest difference', max_abs_diff(hfu, ru), plant)
            call judge(gate, 'masked FSC largest difference', max_abs_diff(hft, rt), plant)
        endif
        call judge(gate, 'randomized FSC largest difference', max_abs_diff(hfn, rn), plant)
        if( plant == REF_PLANT_NONE ) call judge(gate, 'corrected FSC largest difference', max_abs_diff(hfsc, rc), plant)
        call msk%kill
        call e%kill
        call o%kill
    end subroutine check_fsc

    ! ---------------------------------------------------------------- the PCG operator's finalize

    subroutine check_finalize( fx, gate, plant )
        type(masterref_fixture), intent(in)    :: fx
        type(test_gate),         intent(inout) :: gate
        integer,                 intent(in)    :: plant
        integer :: eo
        do eo = 0, 1
            if( .not. fixture_has(fx, trim(merge('fin_even.bin','fin_odd.bin ',eo == 0))) ) &
                &THROW_HARD('the fixture holds no finalize input of the half')
            call check_finalize_half(fx, gate, eo, plant)
        end do
    end subroutine check_finalize

    subroutine check_finalize_half( fx, gate, eo, plant )
        use simple_reconstructor,            only: reconstructor, REC_LAMBDA, REC_OP_KERNEL, read_rec_raw_accum_header
        use simple_test_rec_capture_fixture, only: rec_capture_device
        use simple_kbinterpol,               only: kbinterpol
        use simple_defs,                     only: KBWINSZ, KBALPHA
        use simple_math_ft,                  only: calc_fourier_index
        type(masterref_fixture), intent(in)    :: fx
        type(test_gate),         intent(inout) :: gate
        integer,                 intent(in)    :: eo, plant
        class(reconstructor),     allocatable :: op
        type(rec_capture_device), allocatable :: cap
        complex,                  allocatable :: b(:,:,:), bp(:,:,:)
        real,                     allocatable :: d(:,:,:), dp_(:,:,:), d_raw(:,:,:), x(:,:,:), curve(:)
        real(dp),                 allocatable :: z(:,:,:), precond(:,:,:), khat(:,:,:), prior(:,:,:)
        type(kbinterpol)   :: kbwin
        character(len=256) :: prov
        character(len=16)  :: half
        real(dp)           :: apod(3), scale_ref
        real               :: rsmpd
        integer            :: state, feo, part, nparts, nptcls, rbox, status, nread, nn, h, k, m, q, reslim
        half = trim(merge('even','odd ',eo == 0))
        call read_rec_raw_accum_header(string(trim(fx%dir)//'/fin_'//trim(half)//'.bin'), state, feo, part, nparts, &
            &nptcls, rbox, rsmpd, prov, status)
        if( status /= 0 ) THROW_HARD('unreadable finalize input of the '//trim(half)//' half')
        allocate(op, cap)
        call op%new(rbox, rsmpd, REC_LAMBDA)
        call op%set_window_sphere(fx%msk_crop)
        call op%begin_reduction
        call op%add_raw_accum(string(trim(fx%dir)//'/fin_'//trim(half)//'.bin'), state, feo, part, nparts, trim(prov), nread)
        call op%get_raw_accum(b, d)
        nn = 2*rbox
        ! the packed half: rows 0 .. N/2-1, then the wrapped Nyquist mate (held at h = -N/2) as row N/2
        allocate(bp(0:nn/2,nn,nn), dp_(0:nn/2,nn,nn))
        do m = -nn/2, nn/2-1
            do k = -nn/2, nn/2-1
                do h = 0, nn/2-1
                    bp(h,modulo(k,nn)+1,modulo(m,nn)+1)  = b(h,k,m)
                    dp_(h,modulo(k,nn)+1,modulo(m,nn)+1) = d(h,k,m)
                end do
                bp(nn/2,modulo(k,nn)+1,modulo(m,nn)+1)  = b(-nn/2,k,m)
                dp_(nn/2,modulo(k,nn)+1,modulo(m,nn)+1) = d(-nn/2,k,m)
            end do
        end do
        deallocate(b, d)
        if( fx%l_ml )then
            call op%end_accum(.true., d_raw)
        else
            call op%end_accum(.true.)
        endif
        call op%set_op_mode(REC_OP_KERNEL)
        allocate(x(rbox,rbox,rbox), source=0.)
        call op%solve_accum(x, maxits=1, device=cap)
        if( .not. allocated(cap%precond) ) THROW_HARD('the solve handed the device no preconditioner')
        kbwin = kbinterpol(KBWINSZ, KBALPHA)
        do q = -1, 1
            apod(q+2) = real(kbwin%apod(real(q)), dp)
        end do
        z = ref_rec_fold_rhs(bp, rbox)
        call ref_rec_deapod(z, apod, nn)
        z = z * real(cap%mask, dp)
        call ref_rec_density(dp_, rbox, scale_ref, precond, plant)
        if( plant == REF_PLANT_NONE )then
            call judge(gate, 'finalize '//trim(half)//' right-hand side relative rms', rel_rms(cap%b, z), plant)
            call judge(gate, 'finalize '//trim(half)//' data scale relative difference', &
                &abs(real(op%get_data_scale(),dp) - scale_ref) / abs(scale_ref), plant)
            khat = ref_rec_khat(dp_, apod)
            call judge(gate, 'finalize '//trim(half)//' kernel relative rms', rel_rms(cap%khat, khat), plant)
        endif
        call judge(gate, 'finalize '//trim(half)//' preconditioner relative rms', rel_rms(cap%precond, precond), plant)
        if( fx%l_ml .and. plant == REF_PLANT_NONE )then
            if( .not. fixture_has(fx, 'fsc_curve.txt') ) THROW_HARD('an ML fixture without its FSC curve')
            curve = read_curve(trim(fx%dir)//'/fsc_curve.txt')
            call op%set_window_sphere(fx%msk_crop)
            call op%set_ml_prior(curve, fx%tau, fx%hp)
            call op%regularize_finalized(d_raw)
            call op%set_op_mode(REC_OP_KERNEL)
            call cap%kill
            x = 0.
            call op%solve_accum(x, maxits=1, device=cap)
            reslim = max(6, calc_fourier_index(fx%hp, rbox, rsmpd))
            prior  = ref_rec_ml_prior(dp_, rbox, curve, fx%tau, reslim)
            if( .not. allocated(cap%ml_prior) ) THROW_HARD('the regularized solve handed the device no ML prior')
            call judge(gate, 'finalize '//trim(half)//' ML prior relative rms', rel_rms(cap%ml_prior, prior), plant)
            call ref_rec_density(dp_, rbox, scale_ref, precond, plant, ml_prior=prior)
            call judge(gate, 'finalize '//trim(half)//' ML preconditioner relative rms', &
                &rel_rms(cap%precond, precond), plant)
        endif
        call cap%kill
        call op%kill
        deallocate(op, cap)
    end subroutine check_finalize_half

    ! a curve written one value a line
    function read_curve( fname ) result( curve )
        character(len=*), intent(in) :: fname
        real, allocatable :: curve(:), tmp(:)
        real    :: v
        integer :: funit, ios, n
        allocate(tmp(4096))
        n = 0
        open(newunit=funit, file=fname, status='old', action='read')
        do
            read(funit,*,iostat=ios) v
            if( ios /= 0 ) exit
            n = n + 1
            tmp(n) = v
        end do
        close(funit)
        curve = tmp(1:n)
    end function read_curve

    ! ---------------------------------------------------------------- the NU filter

    ! the filter's device, where this build and node have one, judged by check_nu against its own bounds
    subroutine check_nu_device( fx, gate, plant )
        use simple_compute_route,            only: gpu_route_built
        use simple_gpu_device,               only: gpu_device, gpu_session
        use simple_gpu_traffic,              only: gpu_traffic
        use simple_nu_filter_device,         only: nu_filter_device
        use simple_nu_filter_device_factory, only: make_nu_filter_device
        type(masterref_fixture), intent(in)    :: fx
        type(test_gate),         intent(inout) :: gate
        integer,                 intent(in)    :: plant
        class(nu_filter_device), allocatable :: device
        character(len=:),        allocatable :: message
        type(gpu_device) :: gpu
        type(gpu_traffic), target :: traffic
        type(gpu_session), target :: session
        integer :: status
        if( .not. gpu_route_built() )then
            write(logfhandle,'(A)') '>>> NU device: skipped, built without MLX'
            return
        endif
        call gpu%new
        if( .not. gpu%is_usable() )then
            write(logfhandle,'(A)') '>>> NU device: skipped, '//gpu%why_not()
            call gpu%kill
            return
        endif
        call traffic%new
        call session%new(status, message)
        if( status == 0 ) call make_nu_filter_device(gpu%largest_buffer_bytes(), traffic, device, status, message)
        call gate%check('the filter''s device is made: '//message, status == 0)
        if( status == 0 ) call check_nu(fx, gate, plant, device)
        if( allocated(device) )then
            write(logfhandle,'(A)') '>>> '//device%describe()
            call device%kill
            deallocate(device)
        endif
        call session%kill
        call traffic%kill
        call gpu%kill
    end subroutine check_nu_device

    ! one sequence of the filter on the fixture's pair against the reference, judged by its bounds: the host's, or
    ! the device's where one is given; under a plant the comparison it breaks must fail
    subroutine check_nu( fx, gate, plant, device )
        use simple_nu_filter_device,    only: nu_filter_device
        use simple_image,               only: image
        use simple_test_nu_ref_fixture, only: nu_ref_measures, measure_nu_against_ref, NU_DEVICE_CAND_TOL, &
            &NU_DEVICE_COMP_TOL, NU_DEVICE_LABEL_SHARE, NU_DEVICE_RUNG_STEP
        type(masterref_fixture),           intent(in)    :: fx
        type(test_gate),                   intent(inout) :: gate
        integer,                           intent(in)    :: plant
        class(nu_filter_device), optional, intent(inout) :: device
        type(image), allocatable :: aux_e(:), aux_o(:)
        type(image), allocatable :: env
        type(nu_ref_measures) :: m
        type(image)           :: e, o
        if( .not. fixture_has(fx, 'e.mrc') )then
            call gate%report('NU not judged (the iteration ran no NU filter)', 0.)
            return
        endif
        call read_vol(fx, 'e.mrc', e)
        call read_vol(fx, 'o.mrc', o)
        if( fixture_has(fx, 'aux_e.mrc') .and. fixture_has(fx, 'aux_o.mrc') )then
            allocate(aux_e(1), aux_o(1))
            call read_vol(fx, 'aux_e.mrc', aux_e(1))
            call read_vol(fx, 'aux_o.mrc', aux_o(1))
        endif
        if( fixture_has(fx, 'env.mrc') )then
            allocate(env)
            call read_vol(fx, 'env.mrc', env)
        endif
        ! an auxiliary pair or an envelope the fixture does not hold is an absent argument
        call measure_nu_against_ref(e, o, fx%mskdiam, fx%res0143, plant, m, aux_e, aux_o, env, device)
        call e%kill
        call o%kill
        if( allocated(aux_e) )then
            call aux_e(1)%kill
            call aux_o(1)%kill
        endif
        if( allocated(env) ) call env%kill
        if( present(device) )then
            select case( plant )
                case( REF_PLANT_NONE )
                    call judge_tol(gate, 'device NU candidates largest relative rms', m%cand, NU_DEVICE_CAND_TOL, plant)
                    call gate%metric('device NU labels share differing from the reference', m%label_share, &
                        &NU_DEVICE_LABEL_SHARE, m%label_share <= NU_DEVICE_LABEL_SHARE, upper=.true.)
                    call gate%metric('device NU labels largest rung difference', real(m%label_step), &
                        &real(NU_DEVICE_RUNG_STEP), m%label_step <= NU_DEVICE_RUNG_STEP, upper=.true.)
                    call judge_tol(gate, 'device NU composed even relative rms', m%comp_even, NU_DEVICE_COMP_TOL, plant)
                    call judge_tol(gate, 'device NU composed odd relative rms', m%comp_odd, NU_DEVICE_COMP_TOL, plant)
                case( REF_PLANT_POTTS_COLOUR )
                    call gate%check('plant caught: device NU labels', &
                        &m%label_share > NU_DEVICE_LABEL_SHARE .or. m%label_step > NU_DEVICE_RUNG_STEP)
                case( REF_PLANT_COMPOSE_LABEL )
                    call judge_tol(gate, 'device NU composed even relative rms', m%comp_even, NU_DEVICE_COMP_TOL, plant)
                case DEFAULT
                    THROW_HARD('no device comparison for this plant; check_nu')
            end select
            return
        endif
        select case( plant )
            case( REF_PLANT_NONE )
                call judge(gate, 'NU noise level relative difference', m%noise, plant)
                call judge(gate, 'NU candidates largest relative rms', m%cand, plant)
                call judge(gate, 'NU unaries largest relative rms', m%raw, plant)
                call judge(gate, 'NU smoothed unaries largest relative rms', m%own, plant)
                call gate%report('NU labels share differing from the host', m%label_share)
                call gate%report('NU labels largest rung difference', real(m%label_step))
                call judge(gate, 'NU composed even relative rms', m%comp_even, plant)
                call judge(gate, 'NU composed odd relative rms', m%comp_odd, plant)
            case( REF_PLANT_TENT_WIDTH )
                call judge(gate, 'NU smoothed unaries largest relative rms', m%own, plant)
            case( REF_PLANT_COMPOSE_LABEL )
                call judge(gate, 'NU composed even relative rms', m%comp_even, plant)
            case DEFAULT
                THROW_HARD('no host comparison for this plant; check_nu')
        end select
    end subroutine check_nu

end submodule simple_commanders_test_highlevel_masterref
