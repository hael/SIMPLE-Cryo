!@descr: tests of the class sums on a device: the GPU device against the sums by direct spreading in double precision, held observations against handed ones
module simple_cavg_sum_device_tester
use simple_defs,                     only: dp, DPI
use simple_compute_route,            only: gpu_route_built
use simple_gpu_array_device,         only: gpu_array
use simple_gpu_budget,               only: gpu_budget
use simple_gpu_device,               only: gpu_session, gpu_device
use simple_gpu_traffic,              only: gpu_traffic
use simple_cavg_sum_device,          only: cavg_sum_device, cavg_sum_setup, CSUM_NPLANE, CSUM_PL_SHX, CSUM_PL_SHY, CSUM_PL_WL,&
    &CSUM_PL_CS, CSUM_PL_DFSUM, CSUM_PL_DFDIFF, CSUM_PL_ANGAST, CSUM_PL_PHSHIFT, CSUM_PL_AMP, CSUM_PL_CTF, CSUM_PL_HALF,&
    &CSUM_NPOSE, CSUM_PS_PLANE, CSUM_PS_SLOT, CSUM_PS_COS, CSUM_PS_SIN, CSUM_PS_WEIGHT, cavg_sum_grid_bytes
use simple_cavg_sum_device_factory,  only: make_cavg_sum_device
use simple_ptcl_prep_device,         only: ptcl_prep_device, ptcl_prep_setup, PREP_NSCALARS, PREP_SC_MSK
use simple_ptcl_prep_device_factory, only: make_ptcl_prep_device
use simple_test_pftc_ref_fixture,    only: reference_class_sum
use simple_test_utils,               only: assert_true, assert_int, set_fixed_seed
implicit none

public :: run_all_cavg_sum_device_tests, run_all_cavg_sum_device_matrix_tests
private

integer,  parameter :: CSUM_SEED = 20261224
! the device's sums against the spreading in double: relative rms of the weighted sums and of the weights, over
! every class and half
real(dp), parameter :: REF_TOL_B = 2.5d-5, REF_TOL_D = 1.7d-5
! held observations against the same handed over as the host's planes, their edges' means taken on the host
real(dp), parameter :: HELD_TOL     = 1.d-6
! a planted error must show by this many times the bound
real(dp), parameter :: PLANT_FACTOR = 30._dp
integer,  parameter :: PLANT_NONE = 0, PLANT_SLOT = 1, PLANT_SHIFT_SIGN = 2, PLANT_HALVES = 3, PLANT_WEIGHT = 4
! the pixels of an image's edge whose mean fills its padding
integer,  parameter :: EDGE_STRIP     = 3
! planes a batch that no work share holds
integer,  parameter :: PAST_ANY_SHARE = 500000000

contains

    subroutine run_all_cavg_sum_device_tests()
        write(*,'(A)') '**** running all class-sum device tests ****'
        call test_cavg_sum_device(16, 5, 14, 3, PLANT_NONE)
        call test_cavg_sum_device(16, 5, 14, 3, PLANT_SLOT)
        call test_cavg_sum_device(16, 5, 14, 3, PLANT_SHIFT_SIGN)
        call test_cavg_sum_device(16, 5, 14, 3, PLANT_HALVES)
        call test_cavg_sum_device(16, 5, 14, 3, PLANT_WEIGHT)
        call test_held_observations(32, 24)
        call test_held_observations(24, 24)
    end subroutine run_all_cavg_sum_device_tests

    subroutine run_all_cavg_sum_device_matrix_tests()
        write(*,'(A)') '**** running all class-sum device matrix tests ****'
        call test_cavg_sum_device(24, 1, 40, 1, PLANT_NONE)
        call test_cavg_sum_device(24, 7, 300, 4, PLANT_NONE)
        call test_cavg_sum_device(48, 30, 200, 9, PLANT_NONE)
        call test_held_observations(64, 48)
    end subroutine run_all_cavg_sum_device_matrix_tests

    ! np planes of box pixels with transfer functions and shifts, each at nent rotations with weights in one of ncls
    ! classes and its half: the device's sums against the spreading in double from the numbers the device was
    ! given. plant: an error in what the device is given, which must show
    subroutine test_cavg_sum_device( box, ncls, np, nent, plant )
        integer, intent(in) :: box, ncls, np, nent, plant
        class(cavg_sum_device), allocatable :: device
        type(gpu_device) :: gpu
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(gpu_session), target :: session
        type(cavg_sum_setup) :: setup, given
        character(len=:), allocatable :: message, label
        complex,          allocatable :: y(:,:,:)
        real,             allocatable :: edge(:), pl(:,:), ps(:,:), plg(:,:), psg(:,:), sums(:,:,:,:,:), re(:,:), im(:,:), wsh(:,:)
        complex(dp),      allocatable :: bvals(:,:), b8(:,:,:)
        real(dp),         allocatable :: dvals(:,:), d8(:,:,:)
        real(dp)    :: eb, ed, sb, sd, nb, nd
        complex(dp) :: cv
        real        :: rnd(8), ang
        integer     :: r, i, j, h, k, kp, status, npose, ipose, icls, ih, islot, n1
        label = 'box '//int2char(box)//', '//int2char(ncls)//' classes, '//int2char(np)//' planes at '//int2char(nent)//' rotations'
        if( plant == PLANT_SLOT )       label = label//', planted: a plane off by one'
        if( plant == PLANT_SHIFT_SIGN ) label = label//', planted: a shift of the wrong sign'
        if( plant == PLANT_HALVES )     label = label//', planted: the halves'' weights swapped'
        if( plant == PLANT_WEIGHT )     label = label//', planted: a rotation''s weight ignored'
        write(*,'(A)') 'test_cavg_sum_device: '//label
        if( .not. gpu_route_built() )then
            write(*,'(A)') '    the class-sum device: skipped, built without MLX'
            return
        endif
        call gpu%new
        if( .not. gpu%is_usable() )then
            write(*,'(A)') '    the class-sum device: skipped, '//gpu%why_not()
            return
        endif
        call set_fixed_seed(CSUM_SEED + box + np)
        r = box / 2
        ! the samples' table: frequencies, angles, and a weight a shell that differs between the halves; a sample
        ! past the last shell or in the last column does not count
        setup%ncls   = ncls
        setup%box    = box
        setup%nbatch = np
        allocate(setup%lut(4,-r:r,0:r,2), source=0.)
        allocate(wsh(0:2*box,2))
        call random_number(wsh)
        wsh = 0.5 + wsh
        do ih = 1, 2
            do h = 0, r
                do k = -r, r - 1
                    if( 4 * (h*h + k*k) > 4 * r * r + 2 * r ) cycle
                    setup%lut(1,k,h,ih) = (real(h)**2 + real(k)**2) / real(box)**2
                    setup%lut(2,k,h,ih) = atan2(real(k), real(h))
                    setup%lut(3,k,h,ih) = wsh(nint(2. * sqrt(real(h*h + k*k))),ih)
                    setup%lut(4,k,h,ih) = 0.5 * wsh(nint(2. * sqrt(real(h*h + k*k))),ih) + 0.1 * real(ih)
                enddo
            enddo
        enddo
        ! planes of any values, edges, and each plane's numbers
        npose = np * nent
        allocate(y(r+1,box,np), re(r+1,box), im(r+1,box), edge(np), pl(CSUM_NPLANE,np), ps(CSUM_NPOSE,npose))
        pl = 0.
        ps = 0.
        ipose = 0
        do i = 1, np
            call random_number(re)
            call random_number(im)
            y(:,:,i) = cmplx(re - 0.5, im - 0.5)
            call random_number(rnd)
            edge(i) = 0.2 * (rnd(1) - 0.5)
            pl(CSUM_PL_SHX,i)     = 2. * real(DPI) * (4. * rnd(2) - 2.) / real(box)
            pl(CSUM_PL_SHY,i)     = 2. * real(DPI) * (4. * rnd(3) - 2.) / real(box)
            pl(CSUM_PL_WL,i)      = 0.015
            pl(CSUM_PL_CS,i)      = 0.5 * 0.015**2 * 2.e7
            pl(CSUM_PL_DFSUM,i)   = 2.e4 * (0.8 + 2. * rnd(4))
            pl(CSUM_PL_DFDIFF,i)  = 3.e3 * rnd(5)
            pl(CSUM_PL_ANGAST,i)  = real(DPI) * rnd(6)
            pl(CSUM_PL_PHSHIFT,i) = 0.
            pl(CSUM_PL_AMP,i)     = 0.1
            pl(CSUM_PL_CTF,i)     = real(mod(i, 3))
            pl(CSUM_PL_HALF,i)    = real(mod(i, 2))
            icls = 1 + int(real(ncls) * rnd(7))
            icls = min(ncls, icls)
            do j = 1, nent
                call random_number(rnd(1:2))
                ipose = ipose + 1
                ang   = 2. * real(DPI) * rnd(1)
                ps(CSUM_PS_PLANE,ipose)  = real(i - 1)
                ps(CSUM_PS_SLOT,ipose)   = real(2 * (icls - 1) + mod(i, 2))
                ps(CSUM_PS_COS,ipose)    = cos(ang)
                ps(CSUM_PS_SIN,ipose)    = sin(ang)
                ps(CSUM_PS_WEIGHT,ipose) = 0.25 + rnd(2)
            enddo
        enddo
        ! what the device is given: the same, or with the planted error
        given = setup
        plg   = pl
        psg   = ps
        select case( plant )
            case( PLANT_SHIFT_SIGN )
                plg(CSUM_PL_SHX:CSUM_PL_SHY,:) = -pl(CSUM_PL_SHX:CSUM_PL_SHY,:)
            case( PLANT_HALVES )
                given%lut(:,:,:,1) = setup%lut(:,:,:,2)
                given%lut(:,:,:,2) = setup%lut(:,:,:,1)
            case( PLANT_WEIGHT )
                psg(CSUM_PS_WEIGHT,:) = 1.
        end select
        call traffic%new
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        if( .not. session%is_open() ) call session%new(status, message)
        call make_cavg_sum_device(budget, traffic, device, status, message)
        call assert_int(0, status, 'the class-sum device is made; '//label)
        if( status /= 0 ) return
        call device%open(given, status, message)
        call assert_int(0, status, 'the device opens the sums; '//label)
        if( status /= 0 )then
            write(*,'(A)') '    '//message
            return
        endif
        write(*,'(A)') '    '//device%describe()
        ! in two calls, each with its own planes, so that the sums take more than one batch
        n1 = 2 * (np / 4)
        psg(CSUM_PS_PLANE,n1*nent+1:) = psg(CSUM_PS_PLANE,n1*nent+1:) - real(n1)
        if( plant == PLANT_SLOT )then
            ! every pose takes the next plane of its half, inside its call
            psg(CSUM_PS_PLANE,:n1*nent)   = real(modulo(nint(ps(CSUM_PS_PLANE,:n1*nent)) + 2, n1))
            psg(CSUM_PS_PLANE,n1*nent+1:) = real(modulo(nint(ps(CSUM_PS_PLANE,n1*nent+1:)) - n1 + 2, np - n1 - mod(np - n1, 2)))
        endif
        call device%add(n1, y(:,:,:n1), edge(:n1), plg(:,:n1), n1 * nent, psg(:,:n1*nent), status, message)
        call assert_int(0, status, 'the device takes a batch; '//label)
        call device%add(np - n1, y(:,:,n1+1:), edge(n1+1:), plg(:,n1+1:), (np - n1) * nent, psg(:,n1*nent+1:), status, message)
        call assert_int(0, status, 'the device takes a second batch; '//label)
        if( status /= 0 ) write(*,'(A)') '    '//message
        allocate(sums(3,r+1,box,2,ncls))
        call device%fetch(sums, status, message)
        call assert_true(4_dp * real(size(sums), dp) == real(cavg_sum_grid_bytes(ncls, box), dp), 'the fetched sums have the bytes the port names; '//label)
        call assert_int(0, status, 'the sums come back; '//label)
        if( status /= 0 )then
            write(*,'(A)') '    '//message
            return
        endif
        ! the reference: every pose by direct spreading in double, from the true numbers
        allocate(bvals(0:r,-r:r), dvals(0:r,-r:r), b8(0:r,0:box-1,2*ncls), d8(0:r,0:box-1,2*ncls))
        b8 = cmplx(0._dp, 0._dp, kind=dp)
        d8 = 0._dp
        do ipose = 1, npose
            i     = nint(ps(CSUM_PS_PLANE,ipose)) + 1
            islot = nint(ps(CSUM_PS_SLOT,ipose)) + 1
            ih    = nint(pl(CSUM_PL_HALF,i)) + 1
            bvals = cmplx(0._dp, 0._dp, kind=dp)
            dvals = 0._dp
            do h = 0, r
                do k = -r, r - 1
                    kp = merge(k, k + box, k >= 0) + 1
                    cv = cmplx(y(h+1,kp,i), kind=dp)
                    if( mod(abs(h + k), 2) == 1 ) cv = -cv
                    if( h == 0 .and. k == 0 ) cv = cv + 3._dp * real(edge(i), dp)
                    call sample_value(real(pl(:,i), dp), h, k, box, cv, real(setup%lut(3:4,k,h,ih), dp), bvals(h,k), dvals(h,k))
                enddo
            enddo
            bvals = real(ps(CSUM_PS_WEIGHT,ipose), dp) * bvals
            dvals = real(ps(CSUM_PS_WEIGHT,ipose), dp) * dvals
            call reference_class_sum(box, real(ps(CSUM_PS_COS,ipose), dp), real(ps(CSUM_PS_SIN,ipose), dp), bvals, dvals,&
                &b8(:,:,islot), d8(:,:,islot))
        enddo
        sb = 0._dp; sd = 0._dp; nb = 0._dp; nd = 0._dp
        do icls = 1, ncls
            do ih = 1, 2
                islot = 2 * (icls - 1) + ih
                do k = 0, box - 1
                    do h = 0, r
                        cv = cmplx(sums(1,h+1,k+1,ih,icls), sums(2,h+1,k+1,ih,icls), kind=dp)
                        sb = sb + abs(cv - b8(h,k,islot))**2
                        nb = nb + abs(b8(h,k,islot))**2
                        sd = sd + (real(sums(3,h+1,k+1,ih,icls), dp) - d8(h,k,islot))**2
                        nd = nd + d8(h,k,islot)**2
                    enddo
                enddo
            enddo
        enddo
        eb = sqrt(sb / nb)
        ed = sqrt(sd / nd)
        write(*,'(A,2(1X,ES9.2))') '    device against the reference, sums and weights:', eb, ed
        select case( plant )
            case( PLANT_NONE )
                call assert_true(eb <= REF_TOL_B .and. ed <= REF_TOL_D, 'the device''s sums are the reference''s; '//label)
            case( PLANT_SLOT )
                call assert_true(eb > PLANT_FACTOR * REF_TOL_B, 'a pose that takes another observation is seen; '//label)
            case( PLANT_SHIFT_SIGN )
                call assert_true(eb > PLANT_FACTOR * REF_TOL_B, 'a shift of the wrong sign is seen; '//label)
            case( PLANT_HALVES )
                call assert_true(eb > PLANT_FACTOR * REF_TOL_B .and. ed > PLANT_FACTOR * REF_TOL_D, 'the halves'' weights swapped are seen; '//label)
            case( PLANT_WEIGHT )
                call assert_true(eb > PLANT_FACTOR * REF_TOL_B .and. ed > PLANT_FACTOR * REF_TOL_D, 'a rotation''s weight ignored is seen; '//label)
        end select
        call device%kill
        deallocate(device)
        call budget%kill
        call traffic%kill
        call session%kill
    end subroutine test_cavg_sum_device

    ! Observations the preparation's device leaves on the GPU go into the sums as the same observations fetched and
    ! handed over as the host's planes, their edges' means taken on the host from the images the planes transform
    ! back to: raw images of box pixels cropped to nc
    subroutine test_held_observations( box, nc )
        integer, intent(in) :: box, nc
        integer,                 parameter   :: NP = 9, NCLS = 3
        class(cavg_sum_device),  allocatable :: device
        class(ptcl_prep_device), allocatable :: prep
        class(gpu_array),        allocatable :: hpft, hctf, hobs
        type(gpu_device) :: gpu
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(gpu_session), target :: session
        type(cavg_sum_setup)  :: setup, other
        type(ptcl_prep_setup) :: psetup
        character(len=:), allocatable :: message, label
        complex,          allocatable :: planes(:,:,:), y(:,:,:)
        real,             allocatable :: imgs(:,:,:), scalars(:,:), powers(:,:), pl(:,:), ps(:,:), edge(:)
        real,             allocatable :: sums_held(:,:,:,:,:), sums_host(:,:,:,:,:)
        real     :: rnd(4), ang
        real(dp) :: eb, ed, emean
        integer  :: status, i, r, h, k, kp
        label = 'box '//int2char(box)//' cropped to '//int2char(nc)
        write(*,'(A)') 'test_held_observations: '//label
        if( .not. gpu_route_built() ) return
        call gpu%new
        if( .not. gpu%is_usable() ) return
        call set_fixed_seed(CSUM_SEED + box + nc)
        r = nc / 2
        call traffic%new
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        if( .not. session%is_open() ) call session%new(status, message)
        call make_ptcl_prep_device(budget, traffic, prep, status, message)
        if( failed('the preparation device is made') ) return
        call make_cavg_sum_device(budget, traffic, device, status, message)
        if( failed('the class-sum device is made') ) return
        ! raw images and a preparation that only the observations are read from
        psetup%box      = box
        psetup%box_crop = nc
        psetup%kfrom    = 2
        psetup%edge     = 6
        allocate(psetup%rings(2,4,1), psetup%noise(box*box,2), imgs(box,box,NP), scalars(PREP_NSCALARS,NP), powers(1,NP))
        psetup%rings = reshape([0., -2., 2., 0., 0., 2., -2., 0.], [2,4,1])
        psetup%noise = 1.
        call random_number(imgs)
        scalars = 0.
        scalars(PREP_SC_MSK,:) = 0.4 * real(nc)
        call prep%load(psetup, status, message)
        if( failed('the preparation device takes the pass') ) return
        call prep%prepare(NP, imgs, scalars, .true., hpft, hctf, hobs, powers, status, message)
        if( failed('the observations are prepared') ) return
        allocate(planes(r+1,nc,NP), y(r+1,nc,NP), edge(NP))
        call prep%fetch_obs(hobs, NP, planes, status, message)
        if( failed('the observations come back') ) return
        ! the fetched planes have their centres at the origin and k from below; the device's own have the images
        ! in their box and k from 0
        do i = 1, NP
            do k = -r, r - 1
                kp = merge(k, k + nc, k >= 0) + 1
                do h = 0, r
                    y(h+1,kp,i) = planes(h+1,k+r+1,i)
                    if( mod(abs(h + k), 2) == 1 ) y(h+1,kp,i) = -y(h+1,kp,i)
                enddo
            enddo
            call edge_mean(nc, planes(:,:,i), emean)
            edge(i) = real(emean)
        enddo
        ! the classes' table without shell weights, and poses with transfer functions and shifts
        setup%ncls   = NCLS
        setup%box    = nc
        setup%nbatch = NP
        allocate(setup%lut(4,-r:r,0:r,2), source=0.)
        do h = 0, r
            do k = -r, r - 1
                if( 4 * (h*h + k*k) > 4 * r * r + 2 * r ) cycle
                setup%lut(1,k,h,:) = (real(h)**2 + real(k)**2) / real(nc)**2
                setup%lut(2,k,h,:) = atan2(real(k), real(h))
                setup%lut(3,k,h,:) = 1.
                setup%lut(4,k,h,:) = 1.
            enddo
        enddo
        allocate(pl(CSUM_NPLANE,NP), ps(CSUM_NPOSE,NP), source=0.)
        do i = 1, NP
            call random_number(rnd)
            ang = 2. * real(DPI) * rnd(1)
            pl(CSUM_PL_SHX,i)    = 2. * real(DPI) * (4. * rnd(2) - 2.) / real(nc)
            pl(CSUM_PL_SHY,i)    = 2. * real(DPI) * (4. * rnd(3) - 2.) / real(nc)
            pl(CSUM_PL_WL,i)     = 0.015
            pl(CSUM_PL_CS,i)     = 0.5 * 0.015**2 * 2.e7
            pl(CSUM_PL_DFSUM,i)  = 2.e4 * (0.8 + 2. * rnd(4))
            pl(CSUM_PL_DFDIFF,i) = 1.e3
            pl(CSUM_PL_AMP,i)    = 0.1
            pl(CSUM_PL_CTF,i)    = 1.
            pl(CSUM_PL_HALF,i)   = real(mod(i, 2))
            ps(CSUM_PS_PLANE,i)  = real(i - 1)
            ps(CSUM_PS_SLOT,i)   = real(2 * mod(i, NCLS) + mod(i, 2))
            ps(CSUM_PS_COS,i)    = cos(ang)
            ps(CSUM_PS_SIN,i)    = sin(ang)
            ps(CSUM_PS_WEIGHT,i) = 1.
        enddo
        allocate(sums_held(3,r+1,nc,2,NCLS), sums_host(3,r+1,nc,2,NCLS))
        ! a batch's work is judged at the open, and a batch of more planes than the open's is refused
        other        = setup
        other%nbatch = PAST_ANY_SHARE
        call device%open(other, status, message)
        call assert_true(status /= 0, 'a batch past the work share is refused at the open; '//label)
        other%nbatch = NP - 1
        call device%open(other, status, message)
        if( failed('the sums open for a smaller batch') ) return
        call device%add_held(hobs, nc, NP, pl, NP, ps, status, message)
        call assert_true(status /= 0, 'a batch of more planes than the open''s is refused; '//label)
        call device%open(setup, status, message)
        if( failed('the sums open') ) return
        call device%add_held(hobs, nc, NP, pl, NP, ps, status, message)
        if( failed('the device takes held observations') ) return
        call device%fetch(sums_held, status, message)
        if( failed('the held sums come back') ) return
        call device%open(setup, status, message)
        if( failed('the sums open again') ) return
        call device%add(NP, y, edge, pl, NP, ps, status, message)
        if( failed('the device takes the host''s planes') ) return
        call device%fetch(sums_host, status, message)
        if( failed('the host''s sums come back') ) return
        eb = sqrt(sum(real(sums_held(1:2,:,:,:,:) - sums_host(1:2,:,:,:,:), dp)**2) / sum(real(sums_host(1:2,:,:,:,:), dp)**2))
        ed = sqrt(sum(real(sums_held(3,:,:,:,:) - sums_host(3,:,:,:,:), dp)**2) / sum(real(sums_host(3,:,:,:,:), dp)**2))
        write(*,'(A,2(1X,ES9.2),A,ES9.2)') '    held observations against the host''s planes, sums and weights:', eb, ed,&
            &'; largest edge mean ', maxval(abs(edge))
        call assert_true(eb <= HELD_TOL .and. ed <= HELD_TOL, 'held observations give the sums of the same handed over; '//label)
        call assert_true(maxval(abs(edge)) > 1.e-4, 'the images'' edges have means to take; '//label)
        call hpft%kill
        call hctf%kill
        call hobs%kill
        call device%kill
        call prep%kill
        deallocate(device, prep, hpft, hctf, hobs)
        call budget%kill
        call traffic%kill
        call session%kill

    contains

        logical function failed( what )
            character(len=*), intent(in) :: what
            failed = status /= 0
            call assert_int(0, status, what//'; '//label)
            if( failed ) write(*,'(A)') '    '//message
        end function failed

    end subroutine test_held_observations

    ! The mean of the edge of EDGE_STRIP pixels of the image of n pixels a side whose transform is plane
    ! (0:n/2, -n/2:n/2-1), the image's centre at the origin: by the direct sum back to every edge pixel
    subroutine edge_mean( n, plane, emean )
        integer,  intent(in)  :: n
        complex,  intent(in)  :: plane(0:n/2,-n/2:n/2-1)
        real(dp), intent(out) :: emean
        complex(dp) :: f
        real(dp)    :: v, arg
        integer     :: i, j, h, k, cnt
        emean = 0._dp
        cnt   = 0
        do j = 0, n - 1
            do i = 0, n - 1
                if( i >= EDGE_STRIP .and. i < n - EDGE_STRIP .and. j >= EDGE_STRIP .and. j < n - EDGE_STRIP ) cycle
                v = 0._dp
                do k = -n/2, n/2 - 1
                    do h = 0, n/2
                        f   = cmplx(plane(h,k), kind=dp)
                        arg = 2._dp * DPI * (real(h, dp) * real(i - n/2, dp) + real(k, dp) * real(j - n/2, dp)) / real(n, dp)
                        ! a row's mate is its conjugate at the opposite frequency; the first and the last row hold theirs
                        if( h == 0 .or. h == n/2 )then
                            v = v + real(f * cmplx(cos(arg), sin(arg), kind=dp), dp)
                        else
                            v = v + 2._dp * real(f * cmplx(cos(arg), sin(arg), kind=dp), dp)
                        endif
                    enddo
                enddo
                emean = emean + v
                cnt   = cnt + 1
            enddo
        enddo
        emean = emean / real(cnt, dp)
    end subroutine edge_mean

    ! a sample's weighted value and squared transfer from its plane's numbers q, as the device makes them
    pure subroutine sample_value( q, h, k, box, y, wk, bval, dval )
        real(dp),    intent(in)  :: q(CSUM_NPLANE), wk(2)
        integer,     intent(in)  :: h, k, box
        complex(dp), intent(in)  :: y
        complex(dp), intent(out) :: bval
        real(dp),    intent(out) :: dval
        real(dp) :: c, s2, ang, df, arg
        c = 1._dp
        if( q(CSUM_PL_CTF) > 0.5_dp )then
            s2  = (real(h, dp)**2 + real(k, dp)**2) / real(box, dp)**2
            ang = atan2(real(k, dp), real(h, dp))
            df  = 0.5_dp * (q(CSUM_PL_DFSUM) + cos(2._dp * (ang - q(CSUM_PL_ANGAST))) * q(CSUM_PL_DFDIFF))
            c   = sin(DPI * q(CSUM_PL_WL) * s2 * (df - q(CSUM_PL_CS) * s2) + q(CSUM_PL_PHSHIFT) + q(CSUM_PL_AMP))
            if( q(CSUM_PL_CTF) > 1.5_dp ) c = abs(c)
        endif
        arg  = real(h, dp) * q(CSUM_PL_SHX) + real(k, dp) * q(CSUM_PL_SHY)
        bval = c * wk(1) * cmplx(cos(arg), -sin(arg), kind=dp) * y
        dval = c * c * wk(2)
    end subroutine sample_value

    pure function int2char( i ) result( c )
        integer, intent(in) :: i
        character(len=:), allocatable :: c
        character(len=12) :: buf
        write(buf,'(I0)') i
        c = trim(buf)
    end function int2char

end module simple_cavg_sum_device_tester
