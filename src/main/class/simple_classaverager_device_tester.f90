!@descr: the class sums on a device against cavger_update_sums: one batch through the host's accumulation and through the device's hand-over
! A batch of raw images with shifts, transfer functions, rotations and in-plane entries is summed twice from the
! same records: by cavger_update_sums, and by the preparation's and the class sums' devices through
! cavger_device_setup, cavger_device_poses and cavger_take_device_sums. The two sets of sums must agree, and an
! error planted in what the device is handed must show.
submodule (simple_classaverager:simple_classaverager_restore) simple_classaverager_device_tester
use simple_cmdline,                  only: cmdline
use simple_compute_route,            only: gpu_route_built
use simple_gpu_array_device,         only: gpu_array
use simple_gpu_budget,               only: gpu_budget
use simple_gpu_device,               only: gpu_session, gpu_device
use simple_gpu_traffic,              only: gpu_traffic
use simple_cavg_sum_device,          only: cavg_sum_device, cavg_sum_setup
use simple_cavg_sum_device_factory,  only: make_cavg_sum_device
use simple_ptcl_prep_device,         only: ptcl_prep_device, ptcl_prep_setup, PREP_NSCALARS, PREP_SC_MSK
use simple_ptcl_prep_device_factory, only: make_ptcl_prep_device
use simple_test_utils,               only: assert_true, assert_int, set_fixed_seed
implicit none

integer,  parameter :: DEV_SEED = 20261225
real,     parameter :: DEV_SMPD = 1.3
! the device's sums against the host's from the same records, relative rms over the classes: the numerators and the
! squared transfer's sums
real(dp), parameter :: SUMS_TOL_B = 6.d-6, SUMS_TOL_D = 2.d-6
! a planted error must show by this many times the bound
real(dp), parameter :: PLANT_FACTOR = 30._dp
integer,  parameter :: PLANT_NONE = 0, PLANT_HALVES = 1, PLANT_WEIGHT = 2, PLANT_SHIFT = 3

contains

    module subroutine run_all_cavger_device_tests()
        write(*,'(A)') '**** running all class sums against the host tests ****'
        call test_sums_against_host(48, 32, PLANT_NONE)
        call test_sums_against_host(32, 32, PLANT_NONE)
        call test_sums_against_host(48, 32, PLANT_HALVES)
        call test_sums_against_host(48, 32, PLANT_WEIGHT)
        call test_sums_against_host(48, 32, PLANT_SHIFT)
    end subroutine run_all_cavger_device_tests

    ! np raw images of box pixels, cropped to nc where it is smaller, in classes and halves with shifts, transfer
    ! functions and rotations, some at several in-plane entries. plant: the halves swapped, an entry's weight
    ! ignored, or the shifts' sign wrong in the records the device's poses are made from
    subroutine test_sums_against_host( box, nc, plant )
        integer, intent(in) :: box, nc, plant
        integer,                 parameter           :: NP = 24, NCLS_T = 4, KMAX = 3
        class(parameters),       allocatable, target :: params
        class(builder),          allocatable, target :: build
        class(cmdline),          allocatable         :: cline
        class(cavg_sum_device),  allocatable         :: device
        class(ptcl_prep_device), allocatable         :: prep
        class(gpu_array),        allocatable         :: hpft, hctf, hobs
        type(image),             allocatable         :: ptcl_imgs(:)
        type(gpu_device) :: gpu
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(gpu_session), target :: session
        type(cavg_sum_setup)  :: setup
        type(ptcl_prep_setup) :: psetup
        type(image)           :: raw
        character(len=:), allocatable :: message, label
        complex,          allocatable :: host_e(:,:,:), host_o(:,:,:)
        real,             allocatable :: host_te(:,:,:), host_to(:,:,:), imgs(:,:,:), scalars(:,:), powers(:,:), pl(:,:), ps(:,:)
        real,             allocatable :: sums(:,:,:,:,:), ent_e3(:,:), ent_w(:,:), ent_wd(:,:)
        integer,          allocatable :: ent_n(:), pops_host(:,:)
        real     :: rnd(6), r
        real(dp) :: eb, ed
        integer  :: status, i, j, k, npose
        logical  :: l_crop
        l_crop = nc < box
        label  = 'box '//int2str(box)//merge(' cropped to '//int2str(nc), ' not cropped  ', l_crop)
        if( plant == PLANT_HALVES ) label = trim(label)//', planted: the halves swapped'
        if( plant == PLANT_WEIGHT ) label = trim(label)//', planted: an entry''s weight ignored'
        if( plant == PLANT_SHIFT )  label = trim(label)//', planted: a shift of the wrong sign'
        write(*,'(A)') 'test_sums_against_host: '//trim(label)
        if( .not. gpu_route_built() )then
            write(*,'(A)') '    the class sums on the device: skipped, built without MLX'
            return
        endif
        call gpu%new
        if( .not. gpu%is_usable() )then
            write(*,'(A)') '    the class sums on the device: skipped, '//gpu%why_not()
            return
        endif
        ! the pass's parameters and the masks the builder would make
        allocate(cline, params, build)
        call cline%set('box',      real(box))
        call cline%set('box_crop', real(nc))
        call cline%set('smpd',     DEV_SMPD)
        call cline%set('mskdiam',  0.7 * real(box) * DEV_SMPD)
        call cline%set('ncls',     real(NCLS_T))
        call cline%set('nptcls',   real(NP))
        call cline%set('nthr',     2.)
        call cline%set('ml_reg',   'no')
        call cline%set('oritype',  'ptcl2D')
        call params%new(cline, silent=.true.)
        call set_fixed_seed(DEV_SEED + box + nc)
        allocate(build%lmsk(box,box,1), build%lmsk_crop(nc,nc,1), build%obs_mask(NP))
        build%obs_mask = 0
        do j = 1, box
            do i = 1, box
                build%lmsk(i,j,1) = hyp(i - box/2 - 1, j - box/2 - 1) <= 0.35 * real(box)
            enddo
        enddo
        do j = 1, nc
            do i = 1, nc
                build%lmsk_crop(i,j,1) = hyp(i - nc/2 - 1, j - nc/2 - 1) <= 0.35 * real(nc)
            enddo
        enddo
        call cavger_new(params, build)
        call cavger_init_online(NP, cropped_ptcls=l_crop)
        ! the batch: images with a blob off the centre and a slope, so that edges have means; the records
        allocate(imgs(box,box,NP), ent_e3(KMAX,NP), ent_w(KMAX,NP), source=0.)
        allocate(ent_n(NP), source=0)
        call random_number(imgs)
        do k = 1, NP
            do j = 1, box
                do i = 1, box
                    r = hyp(i - box/2 - 3, j - box/2 + 2)
                    imgs(i,j,k) = imgs(i,j,k) + 2. * exp(-r * r / (0.02 * real(box)**2)) + 0.01 * real(i + 2*j) / real(box)
                enddo
            enddo
            call random_number(rnd)
            precs(k)%pind              = k
            precs(k)%class             = 1 + mod(k, NCLS_T)
            precs(k)%eo                = mod(k, 2)
            precs(k)%e3                = 360. * rnd(1)
            precs(k)%shift             = 6. * rnd(2:3) - 3.
            precs(k)%ctfparams%ctfflag = merge(CTFFLAG_FLIP, CTFFLAG_YES, mod(k, 3) == 0)
            precs(k)%ctfparams%smpd    = DEV_SMPD
            precs(k)%ctfparams%kv      = 300.
            precs(k)%ctfparams%cs      = 2.7
            precs(k)%ctfparams%fraca   = 0.1
            precs(k)%ctfparams%dfx     = 1. + rnd(4)
            precs(k)%ctfparams%dfy     = precs(k)%ctfparams%dfx + 0.1 * rnd(5)
            precs(k)%ctfparams%angast  = 180. * rnd(6)
            if( mod(k, 4) == 0 )then
                call random_number(rnd(1:3))
                ent_n(k)    = KMAX
                ent_e3(:,k) = 360. * rnd(1:3)
                ent_w(:,k)  = [0.5, 0.3, 0.2]
            endif
        enddo
        ! the host: the particles as the batch's preparation hands them to the sums
        call alloc_imgarr(NP, merge(ldim_crop, ldim, l_crop), merge(smpd_crop, smpd, l_crop), ptcl_imgs)
        call raw%new(ldim, smpd)
        do k = 1, NP
            call raw%set_rmat(imgs(:,:,k:k), .false.)
            if( l_crop )then
                call raw%norm_noise_fft_clip_shift(build%lmsk, ptcl_imgs(k), [0.,0.])
                call ptcl_imgs(k)%ifft
            else
                call ptcl_imgs(k)%copy_fast(raw)
            endif
        enddo
        call cavger_update_sums(NP, ptcl_imgs, ent_n=ent_n, ent_e3=ent_e3, ent_w=ent_w)
        host_e    = cavgs%even%cmat
        host_o    = cavgs%odd%cmat
        host_te   = cavgs%even%ctfsq
        host_to   = cavgs%odd%ctfsq
        pops_host = eo_pops
        ! the device: the same raw images prepared there, the same records handed over
        call cavgs%zero_set(.true.)
        eo_pops = 0
        ent_wd  = ent_w
        select case( plant )
            case( PLANT_HALVES )
                precs(1:NP)%eo = 1 - precs(1:NP)%eo
            case( PLANT_WEIGHT )
                where( ent_wd > 0. ) ent_wd = 1. / real(KMAX)
            case( PLANT_SHIFT )
                do k = 1, NP
                    precs(k)%shift = -precs(k)%shift
                enddo
        end select
        call traffic%new
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        if( .not. session%is_open() ) call session%new(status, message)
        call make_ptcl_prep_device(budget, traffic, prep, status, message)
        if( failed('the preparation device is made') ) return
        call make_cavg_sum_device(budget, traffic, device, status, message)
        if( failed('the class-sum device is made') ) return
        psetup%box      = box
        psetup%box_crop = nc
        psetup%kfrom    = 2
        psetup%edge     = nint(COSMSKHALFWIDTH)
        allocate(psetup%rings(2,4,1), psetup%noise(box*box,2), scalars(PREP_NSCALARS,NP), powers(1,NP))
        psetup%rings      = reshape([0., -2., 2., 0., 0., 2., -2., 0.], [2,4,1])
        psetup%noise      = 1.
        psetup%noise(:,1) = merge(0., 1., reshape(build%lmsk(:,:,1), [box*box]))
        scalars = 0.
        scalars(PREP_SC_MSK,:) = 0.3 * real(nc)
        call prep%load(psetup, status, message)
        if( failed('the preparation device takes the pass') ) return
        call prep%prepare(NP, imgs, scalars, .true., hpft, hctf, hobs, powers, status, message)
        if( failed('the observations are prepared') ) return
        call cavger_device_setup(setup)
        call device%open(setup, status, message)
        if( failed('the sums open') ) return
        call cavger_device_poses(NP, pl, npose, ps, ent_n, ent_e3, ent_wd)
        call device%add_held(hobs, nc, NP, pl, npose, ps, status, message)
        if( failed('the device takes the batch') ) return
        allocate(sums(3,nc/2+1,nc,2,NCLS_T))
        call device%fetch(sums, status, message)
        if( failed('the sums come back') ) return
        call cavger_take_device_sums(sums)
        eb = sqrt((sum(abs(cmplx(cavgs%even%cmat - host_e, kind=dp))**2) + sum(abs(cmplx(cavgs%odd%cmat - host_o, kind=dp))**2)) /&
            &(sum(abs(cmplx(host_e, kind=dp))**2) + sum(abs(cmplx(host_o, kind=dp))**2)))
        ed = sqrt((sum(real(cavgs%even%ctfsq - host_te, dp)**2) + sum(real(cavgs%odd%ctfsq - host_to, dp)**2)) /&
            &(sum(real(host_te, dp)**2) + sum(real(host_to, dp)**2)))
        write(*,'(A,2(1X,ES9.2))') '    the device''s sums against cavger_update_sums, numerators and squared transfer:', eb, ed
        select case( plant )
            case( PLANT_NONE )
                call assert_true(eb <= SUMS_TOL_B .and. ed <= SUMS_TOL_D, 'the device''s sums are cavger_update_sums''; '//trim(label))
                call assert_true(all(eo_pops == pops_host), 'the populations are counted as the host counts them; '//trim(label))
            case( PLANT_HALVES )
                call assert_true(eb > PLANT_FACTOR * SUMS_TOL_B .and. ed > PLANT_FACTOR * SUMS_TOL_D, 'the halves swapped are seen; '//trim(label))
            case( PLANT_WEIGHT )
                call assert_true(eb > PLANT_FACTOR * SUMS_TOL_B .and. ed > PLANT_FACTOR * SUMS_TOL_D, 'an entry''s weight ignored is seen; '//trim(label))
            case( PLANT_SHIFT )
                call assert_true(eb > PLANT_FACTOR * SUMS_TOL_B, 'a shift of the wrong sign is seen; '//trim(label))
        end select
        call hpft%kill
        call hctf%kill
        call hobs%kill
        call device%kill
        call prep%kill
        deallocate(device, prep, hpft, hctf, hobs)
        call budget%kill
        call traffic%kill
        call session%kill
        call raw%kill
        call dealloc_imgarr(ptcl_imgs)
        call cavger_dealloc_online
        call cavger_kill
        p_ptr => null()
        b_ptr => null()
        deallocate(build%lmsk, build%lmsk_crop, build%obs_mask)
        deallocate(cline, params, build)

    contains

        logical function failed( what )
            character(len=*), intent(in) :: what
            failed = status /= 0
            call assert_int(0, status, what//'; '//trim(label))
            if( failed ) write(*,'(A)') '    '//message
        end function failed

    end subroutine test_sums_against_host

end submodule simple_classaverager_device_tester
