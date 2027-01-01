!@descr: unit test routines for masks: mask bounds, graphene shells, real-space masks and binary images
module simple_image_msk_tester
use simple_test_utils ! assertions etc.
use simple_test_image_fixture, only: draw_square
use simple_defs ! COSMSKHALFWIDTH, GRAPHENE_BAND1/2/3, TINY
use simple_image,          only: image, unmemoize_mask_coords
use simple_image_bin,      only: image_bin
use simple_image_msk,      only: image_msk, automask2D, automask2D_mskdiam, read_mskfile
use simple_parameters,     only: parameters
use simple_syslib,         only: del_file
use simple_math,           only: bounds_from_mask3D
use simple_math_ft,        only: get_resarr, calc_graphene_mask
use simple_string,         only: string
use simple_string_utils,   only: int2str
use simple_cmdline,        only: cmdline
use simple_forked_process, only: forked_process, FORK_STATUS_FAILED, FORK_STATUS_STOPPED
implicit none
private
public :: run_all_mask_tests, run_all_nano_mask_tests, run_all_image_bin_tests

real, parameter :: EPS = 1.0e-5

! a process that reads a mask file at the grid its command line gives (whether the reader stops)
type, extends(forked_process) :: mskfile_reader_child
  contains
    procedure :: execute => read_mskfile_in_child
end type mskfile_reader_child

contains

    !==================================================================
    ! sub-suite 'nano mask'
    !==================================================================

    subroutine run_all_nano_mask_tests()
        integer, parameter   :: NIMGS            = 3, BOX = 96, CENTRE = BOX / 2 + 1
        integer, parameter   :: NGROW            = 2, WINSZ = 1, EDGE = 4
        integer, parameter   :: RADII(NIMGS)     = [10, 14, 18]
        integer, parameter   :: OFFSETS(2,NIMGS) = reshape([0, 0, 5, -3, -6, 4], [2,NIMGS])
        real,    parameter   :: SMPD             = 1.0
        real,    allocatable :: diams(:), shifts(:,:), mask(:,:,:)
        type(parameters) :: params
        type(image)      :: imgs(NIMGS)
        real             :: mask_centre(3), expected_diam
        integer          :: i, x, y

        call cleanup_nano_mask_files
        params%amsklp  = 8.0
        params%automsk = 'no'
        params%msk     = 40.0
        params%part    = 1
        do i = 1, NIMGS
            call imgs(i)%new([BOX, BOX, 1], SMPD, wthreads=.false.)
            imgs(i) = 0.0
            do y = 1, BOX
                do x = 1, BOX
                    if( (x - CENTRE - OFFSETS(1,i))**2 + (y - CENTRE - OFFSETS(2,i))**2 <= RADII(i)**2 )then
                        call imgs(i)%set([x, y, 1], 1.0)
                    endif
                end do
            end do
        end do

        call automask2D(params, imgs, NGROW, WINSZ, EDGE, diams, shifts, verbose=.false.)
        call assert_int(NIMGS, size(diams), 'nano_mask returns one diameter per image')
        call assert_int(NIMGS, size(shifts,1), 'nano_mask returns one shift per image')
        call assert_int(2, size(shifts,2), 'nano_mask returns two coordinates per shift')
        do i = 1, NIMGS
            expected_diam = 2.0 * real(RADII(i) + NGROW) * SMPD
            call assert_real(expected_diam, diams(i), 4.0, 'nano_mask recovers disc diameter')
            call assert_real(real(OFFSETS(1,i)), shifts(i,1), 1.5, 'nano_mask recovers horizontal offset')
            call assert_real(real(OFFSETS(2,i)), shifts(i,2), 1.5, 'nano_mask recovers vertical offset')
            mask = imgs(i)%get_rmat()
            call assert_true(minval(mask) >= 0.0 .and. maxval(mask) <= 1.0, 'nano_mask values remain within [0,1]')
            call assert_real(1.0, mask(CENTRE + OFFSETS(1,i), CENTRE + OFFSETS(2,i), 1), 1.e-6, &
                &'nano_mask keeps the detected object centre')
            call assert_real(0.0, mask(1,1,1), 1.e-6, 'nano_mask excludes the far corner')
            call imgs(i)%masscen(mask_centre)
            call assert_real(shifts(i,1), mask_centre(1), 0.75, 'nano_mask soft-mask centre agrees with reported x shift')
            call assert_real(shifts(i,2), mask_centre(2), 0.75, 'nano_mask soft-mask centre agrees with reported y shift')
        end do
        call assert_true(all(diams(2:NIMGS) > diams(1:NIMGS-1)), &
            &'nano_mask recovered diameters preserve the input size ordering')

        do i = 1, NIMGS
            call imgs(i)%kill
        end do
        if( allocated(diams)  ) deallocate(diams)
        if( allocated(shifts) ) deallocate(shifts)
        if( allocated(mask)   ) deallocate(mask)
        call test_estimate_spher_mask_diam()
        call unmemoize_mask_coords
        call cleanup_nano_mask_files
    end subroutine run_all_nano_mask_tests

    ! the particle diameter that detect_atoms turns into its mask, on a sphere off the box centre along all three
    ! axes: low-passed at 5 A it reads about 1 A wider than drawn (13.3 A for 12 A in a numpy check)
    subroutine test_estimate_spher_mask_diam()
        integer,           parameter   :: BOX  = 64, OFFSET(3) = [4, -3, 5]
        real,              parameter   :: SMPD = 0.5, RAD = 6.0
        class(parameters), allocatable :: params
        type(image)     :: vol
        type(image_msk) :: mskvol
        integer         :: i, j, k, c(3)
        real            :: diam
        write(*,'(A)') 'test_estimate_spher_mask_diam'
        allocate(parameters :: params)
        params%part = 1
        call vol%new([BOX,BOX,BOX], SMPD)
        vol = 0.
        c   = BOX / 2 + 1 + OFFSET
        do k = 1,BOX
            do j = 1,BOX
                do i = 1,BOX
                    if( real(sum(([i,j,k] - c)**2)) * SMPD**2 <= RAD**2 ) call vol%set([i,j,k], 1.)
                enddo
            enddo
        enddo
        call mskvol%estimate_spher_mask_diam(params, vol, AMSKLP_NANO, diam)
        call assert_real(2. * RAD, diam, 2., 'estimate_spher_mask_diam: diameter of an off-centre sphere')
        call mskvol%kill_bimg
        call vol%kill
        deallocate(params)
    end subroutine test_estimate_spher_mask_diam

    subroutine cleanup_nano_mask_files()
        call del_file('binarized_automask2D.mrc')
        call del_file('masks_automask2D.mrc')
    end subroutine cleanup_nano_mask_files

    !==================================================================
    ! sub-suite 'masks'
    !==================================================================

    subroutine run_all_mask_tests()
        write(*,'(A)') '**** running all mask tests ****'
        call test_bounds_from_mask3D()
        call test_graphene_mask()
        call test_disc_and_cos_edge()
        call test_mask2D_semantics()
        call test_mask3D_semantics()
        call test_masks_parallel_equals_serial()
        call test_automask2D_mskdiam()
        call test_automask3D_fill_holes()
        call test_density_support_envelope()
        call test_read_mskfile_domain()
        call test_read_mskfile_stops()
        call unmemoize_mask_coords ! leave no module state behind
    end subroutine run_all_mask_tests

    subroutine test_automask3D_fill_holes()
        integer,           parameter   :: BOX = 32
        class(parameters), allocatable :: params
        real,              allocatable :: rho(:,:,:), core_values(:,:,:)
        type(image)     :: vol, core
        type(image_msk) :: msk
        write(*,'(A)') 'test_automask3D_fill_holes'
        allocate(params, rho(BOX,BOX,BOX))
        params%part = 1
        rho = 0.
        rho(5:28,5:28,5:28) = 1.
        rho(12:20,12:20,12:20) = 0.
        call vol%new([BOX,BOX,BOX], 1.)
        call vol%set_rmat(rho, .false.)
        call msk%automask3D(params, vol, .false., pix_thres=0.5, lp_override=2., l_report=.false., &
            &binwidth_override=0, edge_override=1, core=core)
        core_values = core%get_rmat()
        call assert_real(0., core_values(16,16,16), EPS, 'automask3D leaves holes by default')
        call msk%automask3D(params, vol, .false., pix_thres=0.5, lp_override=2., l_report=.false., &
            &binwidth_override=0, edge_override=1, core=core, l_fill_holes=.true.)
        core_values = core%get_rmat()
        call assert_real(1., core_values(16,16,16), EPS, 'automask3D fills enclosed holes when enabled')
        call assert_real(0., core_values(1,1,1), EPS, 'automask3D keeps exterior background')
        call core%kill
        call msk%kill
        call vol%kill
        deallocate(params)
    end subroutine test_automask3D_fill_holes

    ! the density support of the PCG solve (build_rec_density_support: automask3D, not tight, low-passed at
    ! envmsklp) on two Gaussian blobs off the centre of a 144 A box. The support reaches (binwidth + edge) *
    ! smpd = 10.5 A beyond its binary core, 4.2 sigma of the wider blob, beyond which a 3D Gaussian keeps less
    ! than 5e-4 of its mass: with the blob centres in the core it holds at least 0.999 of the phantom's mass.
    ! Voxels beyond 4 sigma + envmsklp + 10.5 A of both centres are solvent. Negative control: built from the
    ! phantom shifted by 60 A, 49 A clear of it, the support covers less than half of the unshifted phantom.
    subroutine test_density_support_envelope()
        integer,           parameter   :: BOX        = 96, NB = 2
        real,              parameter   :: SMPD       = 1.5
        real,              parameter   :: CTRS(3,NB) = reshape([-5., 3., 2., 6., -4., -3.], [3,NB]) ! A from the box centre
        real,              parameter   :: SIGS(NB)   = [2.5, 2.0], AMPS(NB) = [1.0, 0.7]
        real,              parameter   :: SHIFT_X    = 60.                                          ! A, the negative control's displacement
        real,              parameter   :: MASS_FLOOR = 0.999, CONTROL_CEIL = 0.5
        class(parameters), allocatable :: params
        real,              allocatable :: rho(:,:,:), sup(:,:,:), cor(:,:,:)
        type(image)     :: vol
        type(image_msk) :: msk
        real            :: c0(3), rout, mass_tot, mass_in, mass_ctrl
        integer         :: i, j, k, b, ic(3)
        logical         :: centres_in, solvent_out
        write(*,'(A)') 'test_density_support_envelope'
        allocate(parameters :: params)
        params%part = 1
        c0 = real(BOX / 2 + 1)
        call vol%new([BOX,BOX,BOX], SMPD)
        rho = blobs(0.)
        call vol%set_rmat(rho, .false.)
        ! A one-voxel cosine edge is zero at every sample outside the undilated component.
        call msk%automask3D(params, vol, .false., lp_override=params%envmsklp, l_report=.false., &
            &binwidth_override=0, edge_override=1)
        cor = msk%get_rmat()
        call msk%automask3D(params, vol, .false., lp_override=params%envmsklp, l_report=.false.)
        sup = msk%get_rmat()
        centres_in = .true.
        do b = 1, NB
            ic = nint(c0 + CTRS(:,b) / SMPD)
            centres_in = centres_in .and. cor(ic(1),ic(2),ic(3)) > 0.5
        enddo
        call assert_true(centres_in, 'density support: every blob centre lies in the binary core')
        mass_tot = sum(rho)
        mass_in  = sum(rho, mask=sup > 0.)
        call assert_true(mass_in >= MASS_FLOOR * mass_tot, 'density support: it holds the phantom''s mass')
        rout = 4. * maxval(SIGS) + params%envmsklp + real(params%binwidth + params%edge) * SMPD
        solvent_out = .true.
        do k = 1, BOX
            do j = 1, BOX
                do i = 1, BOX
                    if( all([(norm2(([real(i), real(j), real(k)] - c0) * SMPD - CTRS(:,b)), b = 1, NB)] > rout) ) &
                        &solvent_out = solvent_out .and. sup(i,j,k) <= 0.
                enddo
            enddo
        enddo
        call assert_true(solvent_out, 'density support: solvent far from the phantom is outside it')
        ! the negative control: the support follows the density, it is no fixed sphere
        call vol%set_rmat(blobs(SHIFT_X), .false.)
        call msk%automask3D(params, vol, .false., lp_override=params%envmsklp, l_report=.false.)
        sup = msk%get_rmat()
        mass_ctrl = sum(rho, mask=sup > 0.)
        call assert_true(mass_ctrl < CONTROL_CEIL * mass_tot, &
            &'density support: built from the shifted phantom it does not cover the unshifted one')
        call msk%kill
        call vol%kill
        deallocate(params)

    contains

        ! the phantom displaced by dx A along x
        function blobs( dx ) result( r )
            real, intent(in) :: dx
            real    :: r(BOX,BOX,BOX), p(3)
            integer :: ii, jj, kk, bb
            r = 0.
            do kk = 1, BOX
                do jj = 1, BOX
                    do ii = 1, BOX
                        p = ([real(ii), real(jj), real(kk)] - c0) * SMPD
                        do bb = 1, NB
                            r(ii,jj,kk) = r(ii,jj,kk) + AMPS(bb) * &
                                &exp(-sum((p - CTRS(:,bb) - [dx, 0., 0.])**2) / (2. * SIGS(bb)**2))
                        enddo
                    enddo
                enddo
            enddo
        end function blobs

    end subroutine test_density_support_envelope

    ! A soft sphere at the particles' box (128 at 1 A, radius 30 px, cosine edge 3 or 6 px) read at 80, 1.6 A: weights in
    ! [0,1], the plateau above 0.9, none positive beyond the domain dilated by one working voxel; the crop without the
    ! floor rings there (control)
    subroutine test_read_mskfile_domain()
        integer, parameter   :: NBOX = 128, BOX_T = 80, NEDGE = 2
        real,    parameter   :: SMPD = 1.0, SMPD_T = SMPD * real(NBOX) / real(BOX_T), RADIUS = 30.
        integer, parameter   :: EDGES(NEDGE) = [3, 6]
        real,    allocatable :: w(:,:,:), raw(:,:,:)
        type(image)  :: msk, cropped
        type(string) :: saved, root, fname
        real         :: dom_a, d, plateau_min
        integer      :: iedge, i, j, k, nfail0, nout, nout_raw, ct
        logical      :: in_range
        write(*,'(A)') 'test_read_mskfile_domain'
        nfail0 = tests_failed
        call enter_fixture('read_mskfile', saved, root)
        ct = BOX_T / 2 + 1
        do iedge = 1, NEDGE
            fname = 'soft_sphere_edge'//int2str(EDGES(iedge))//'.mrc'
            call msk%new([NBOX,NBOX,NBOX], SMPD)
            call msk%set_rmat(soft_sphere(NBOX, RADIUS, real(EDGES(iedge))), .false.)
            call msk%write(fname)
            call msk%kill
            dom_a = (RADIUS + real(EDGES(iedge))) * SMPD
            call read_mskfile(fname, NBOX, SMPD, 2. * dom_a, BOX_T, SMPD_T, msk, 'masks suite')
            w = msk%get_rmat()
            call cropped%read_and_crop(fname, SMPD, BOX_T, SMPD_T)
            raw = min(1., max(0., cropped%get_rmat()))
            in_range    = all(w >= 0.) .and. all(w <= 1.)
            plateau_min = 1.
            nout        = 0
            nout_raw    = 0
            do k = 1, BOX_T
                do j = 1, BOX_T
                    do i = 1, BOX_T
                        d = SMPD_T * norm2(real([i - ct, j - ct, k - ct]))
                        if( d <= RADIUS * SMPD - sqrt(3.) * SMPD_T ) plateau_min = min(plateau_min, w(i,j,k))
                        if( d > dom_a + sqrt(3.) * SMPD_T )then
                            if( w(i,j,k)   > 0. ) nout     = nout + 1
                            if( raw(i,j,k) > 0. ) nout_raw = nout_raw + 1
                        endif
                    enddo
                enddo
            enddo
            call assert_true(in_range, 'read_mskfile: every weight on the working grid lies in [0,1]')
            call assert_true(plateau_min > 0.9, 'read_mskfile: the sphere''s plateau keeps weights above 0.9')
            call assert_int(0, nout, 'read_mskfile: no weight outside the native domain dilated by one working voxel')
            call assert_true(nout_raw > 0, 'read_mskfile control: the crop without the floor rings outside the domain')
            call msk%kill
            call cropped%kill
        enddo
        call leave_fixture(saved, root, nfail0)
    end subroutine test_read_mskfile_domain

    ! The reader stops on a mask file of another box than the particles', on a weight outside [0,1] by more than 1e-6
    ! (either side) and on a mask with no weight above 0.5; a weight 5e-7 above 1 is accepted, as is the plain sphere
    subroutine test_read_mskfile_stops()
        integer,        parameter   :: NBOX = 32
        real,           parameter   :: SMPD = 1.0
        class(cmdline), allocatable :: cline
        type(mskfile_reader_child) :: child
        type(image)                :: msk
        type(string)               :: saved, root
        real, allocatable :: w(:,:,:)
        integer :: nfail0
        write(*,'(A)') 'test_read_mskfile_stops'
        nfail0 = tests_failed
        call enter_fixture('read_mskfile_stops', saved, root)
        allocate(cline)
        w = soft_sphere(NBOX, 8., 3.)
        call write_mask('sphere.mrc', w)
        w(NBOX/2+1,NBOX/2+1,NBOX/2+1) = 1.01
        call write_mask('above_one.mrc', w)
        w(NBOX/2+1,NBOX/2+1,NBOX/2+1) = 1. + 5.e-7
        call write_mask('within_tolerance.mrc', w)
        w = soft_sphere(NBOX, 8., 3.)
        w(1,1,1) = -0.01
        call write_mask('below_zero.mrc', w)
        w = 0.5 * soft_sphere(NBOX, 8., 3.)
        call write_mask('half_weight.mrc', w)
        call cline%set('box',       NBOX)
        call cline%set('smpd',      SMPD)
        call cline%set('box_crop',  20)
        call cline%set('smpd_crop', SMPD * real(NBOX) / 20.)
        call cline%set('mskdiam',   20.)
        call reader_case('sphere.mrc',           NBOX,     FORK_STATUS_STOPPED, 'accepts a [0,1] mask at its box')
        call reader_case('within_tolerance.mrc', NBOX,     FORK_STATUS_STOPPED, 'accepts a weight 5e-7 above 1')
        call reader_case('sphere.mrc',           NBOX + 2, FORK_STATUS_FAILED,  'stops on a mask of another box')
        call reader_case('above_one.mrc',        NBOX,     FORK_STATUS_FAILED,  'stops on a weight above 1 + 1e-6')
        call reader_case('below_zero.mrc',       NBOX,     FORK_STATUS_FAILED,  'stops on a weight below -1e-6')
        call reader_case('half_weight.mrc',      NBOX,     FORK_STATUS_FAILED,  'stops with no weight above 0.5')
        call cline%kill
        deallocate(cline)
        call leave_fixture(saved, root, nfail0)

    contains

        subroutine write_mask( name, vals )
            character(len=*), intent(in) :: name
            real,             intent(in) :: vals(:,:,:)
            call msk%new([NBOX,NBOX,NBOX], SMPD)
            call msk%set_rmat(vals, .false.)
            call msk%write(string(name))
            call msk%kill
        end subroutine write_mask

        subroutine reader_case( name, box, expected, label )
            character(len=*), intent(in) :: name, label
            integer,          intent(in) :: box, expected
            call cline%set('mskfile', name)
            call cline%set('box',     box)
            call child%start(name=string('READ_MSKFILE'), cline=cline)
            call child%await_final_status()
            call assert_int(expected, child%status(), 'read_mskfile '//label)
            call child%destroy
        end subroutine reader_case

    end subroutine test_read_mskfile_stops

    ! a sphere of radius rad (pixels) about the box centre, with a cosine edge of width edge (pixels) outside it
    function soft_sphere( n, rad, edge ) result( w )
        integer, intent(in) :: n
        real,    intent(in) :: rad, edge
        real, allocatable :: w(:,:,:)
        real    :: r
        integer :: i, j, k, c
        allocate(w(n,n,n))
        c = n / 2 + 1
        do k = 1, n
            do j = 1, n
                do i = 1, n
                    r = norm2(real([i - c, j - c, k - c]))
                    if( r <= rad )then
                        w(i,j,k) = 1.
                    else if( r >= rad + edge )then
                        w(i,j,k) = 0.
                    else
                        w(i,j,k) = 0.5 * (1. + cos(PI * (r - rad) / edge))
                    endif
                enddo
            enddo
        enddo
    end function soft_sphere

    subroutine read_mskfile_in_child( self, cline )
        class(mskfile_reader_child), intent(inout) :: self
        class(cmdline),              intent(inout) :: cline
        type(image) :: img
        call read_mskfile(cline%get_carg('mskfile'), cline%get_iarg('box'), cline%get_rarg('smpd'), &
            &cline%get_rarg('mskdiam'), cline%get_iarg('box_crop'), cline%get_rarg('smpd_crop'), img, 'child')
        call img%kill
    end subroutine read_mskfile_in_child

    !---------------- the threaded path ----------------

    ! the real-space mask routines inside an OpenMP loop give the serial result. The mask
    ! coordinates are memoised in module variables keyed on the box and the routines stop inside
    ! a parallel region when the memo does not match, so the threaded path (memoise once outside,
    ! mask many inside) is a contract of its own. A team of three threads, whatever
    ! OMP_NUM_THREADS says (was the msk_routines test program, which needed the environment)
    subroutine test_masks_parallel_equals_serial()
        integer, parameter :: NIMGS = 8, BOX2 = 128, BOX3 = 48, NTEAM = 3
        real,    parameter :: SMPD = 1.0
        type(image) :: stk(NIMGS), ref(NIMGS)
        integer     :: i
        write(*,'(A)') 'test_masks_parallel_equals_serial'
        call check_2d('mask2D_soft',    1)
        call check_2d('mask2D_softavg', 2)
        call check_2d('mask2D_hard',    3)
        call check_3d('mask3D_soft',    1)
        call check_3d('mask3D_softavg', 2)
        call check_3d('mask3D_hard',    3)
        do i = 1,NIMGS
            call stk(i)%kill
            call ref(i)%kill
        end do
        call unmemoize_mask_coords

    contains

        subroutine fill( ldim )
            integer, intent(in) :: ldim(3)
            integer :: j
            do j = 1,NIMGS
                call stk(j)%new(ldim, SMPD)
                call stk(j)%gauran(0.0, 1.0)
            end do
        end subroutine fill

        subroutine mask_2d( img, which, mskrad )
            type(image), intent(inout) :: img
            integer,     intent(in)    :: which
            real,        intent(in)    :: mskrad
            select case(which)
                case(1); call img%mask2D_soft(mskrad)
                case(2); call img%mask2D_softavg(mskrad)
                case(3); call img%mask2D_hard(mskrad)
            end select
        end subroutine mask_2d

        subroutine mask_3d( img, which, mskrad )
            type(image), intent(inout) :: img
            integer,     intent(in)    :: which
            real,        intent(in)    :: mskrad
            select case(which)
                case(1); call img%mask3D_soft(mskrad)
                case(2); call img%mask3D_softavg(mskrad)
                case(3); call img%mask3D_hard(mskrad)
            end select
        end subroutine mask_3d

        subroutine check_2d( name, which )
            character(len=*), intent(in) :: name
            integer,          intent(in) :: which
            real    :: mskrad, maxdiff
            integer :: j
            mskrad = real(BOX2)/3.0
            call unmemoize_mask_coords
            call fill([BOX2,BOX2,1])
            do j = 1,NIMGS
                call ref(j)%copy(stk(j))
                call mask_2d(ref(j), which, mskrad) ! serial reference
            end do
            call unmemoize_mask_coords
            call stk(1)%memoize_mask_coords ! once, outside the parallel region
            !$omp parallel do num_threads(NTEAM) default(shared) private(j) schedule(static)
            do j = 1,NIMGS
                call mask_2d(stk(j), which, mskrad)
            end do
            !$omp end parallel do
            maxdiff = 0.0
            do j = 1,NIMGS
                maxdiff = max(maxdiff, maxval(abs(stk(j)%get_rmat() - ref(j)%get_rmat())))
            end do
            call assert_real(0.0, maxdiff, 1.0e-6, name//': the threaded result equals the serial one')
        end subroutine check_2d

        subroutine check_3d( name, which )
            character(len=*), intent(in) :: name
            integer,          intent(in) :: which
            real    :: mskrad, maxdiff
            integer :: j
            mskrad = real(BOX3)/3.0
            call unmemoize_mask_coords
            call fill([BOX3,BOX3,BOX3])
            do j = 1,NIMGS
                call ref(j)%copy(stk(j))
                call mask_3d(ref(j), which, mskrad)
            end do
            call unmemoize_mask_coords
            call stk(1)%memoize_mask_coords
            !$omp parallel do num_threads(NTEAM) default(shared) private(j) schedule(static)
            do j = 1,NIMGS
                call mask_3d(stk(j), which, mskrad)
            end do
            !$omp end parallel do
            maxdiff = 0.0
            do j = 1,NIMGS
                maxdiff = max(maxdiff, maxval(abs(stk(j)%get_rmat() - ref(j)%get_rmat())))
            end do
            call assert_real(0.0, maxdiff, 1.0e-6, name//': the threaded result equals the serial one')
        end subroutine check_3d

    end subroutine test_masks_parallel_equals_serial

    !---------------- automask2D_mskdiam ----------------

    ! the particle box is the largest diameter plus two soft edges, rounded to even pixels and
    ! capped at the images' box; the mask diameter is MSK_EXP_FAC times its size
    subroutine test_automask2D_mskdiam()
        integer :: box_for_pick
        real    :: moldiam, mskdiam
        write(*,'(A)') 'test_automask2D_mskdiam'
        ! 150 A at 1.3 A/px: 115.4 + 12 px rounds to 128 px
        call automask2D_mskdiam(150., 1.3, 256, box_for_pick, moldiam, mskdiam)
        call assert_int(128, box_for_pick, 'particle box: diameter plus two soft edges, even')
        call assert_real(1.3 * 128., moldiam, 1.e-3, 'particle size in A')
        call assert_real(MSK_EXP_FAC * 1.3 * 128., mskdiam, 1.e-3, 'mask diameter: MSK_EXP_FAC x particle size')
        ! 400 A would need 320 px: capped at the images' 256
        call automask2D_mskdiam(400., 1.3, 256, box_for_pick, moldiam, mskdiam)
        call assert_int(256, box_for_pick, 'particle box capped at the images'' box')
        call assert_real(MSK_EXP_FAC * 1.3 * 256., mskdiam, 1.e-3, 'mask diameter of the capped box')
    end subroutine test_automask2D_mskdiam

    !---------------- bounds_from_mask3D ----------------

    ! the bounds must contain every set voxel and be tight for a centred cube;
    ! the search runs inwards from the faces to the centre, so a mask that does
    ! not straddle the centre is still contained, just not tightly
    subroutine test_bounds_from_mask3D()
        integer, parameter   :: BOX = 64, RAD = 10
        logical, allocatable :: mask(:,:,:)
        type(image) :: cube
        integer     :: lb(3), ub(3), lo(3), hi(3), i
        write(*,'(A)') 'test_bounds_from_mask3D'
        call cube%new([BOX,BOX,BOX], 1.0)
        call draw_square(cube, RAD)
        mask = cube%bin2logical()
        call assert_int((2*RAD)**3, count(mask), 'draw_square sets (2*rad)^3 voxels')
        call bounds_from_mask3D(mask, lb, ub)
        call brute_force_bounds(mask, lo, hi)
        do i = 1,3
            call assert_int(lo(i), lb(i), 'bounds_from_mask3D: lower bound of a centred cube is tight')
            call assert_int(hi(i), ub(i), 'bounds_from_mask3D: upper bound of a centred cube is tight')
        end do
        call assert_int(BOX/2 - RAD + 1, lb(1), 'bounds_from_mask3D: lower bound is box/2-rad+1')
        call assert_int(BOX/2 + RAD,     ub(1), 'bounds_from_mask3D: upper bound is box/2+rad')
        ! empty mask: the bounds cross
        mask = .false.
        call bounds_from_mask3D(mask, lb, ub)
        call assert_true(all(lb > ub), 'bounds_from_mask3D: empty mask gives crossed bounds')
        ! one voxel off centre: contained
        mask(10, 20, 40) = .true.
        call bounds_from_mask3D(mask, lb, ub)
        call assert_true(lb(1) <= 10 .and. ub(1) >= 10, 'bounds_from_mask3D: off-centre voxel contained (x)')
        call assert_true(lb(2) <= 20 .and. ub(2) >= 20, 'bounds_from_mask3D: off-centre voxel contained (y)')
        call assert_true(lb(3) <= 40 .and. ub(3) >= 40, 'bounds_from_mask3D: off-centre voxel contained (z)')
        call cube%kill
        deallocate(mask)

    contains

        subroutine brute_force_bounds( m, lo, hi )
            logical, intent(in)  :: m(:,:,:)
            integer, intent(out) :: lo(3), hi(3)
            integer :: i
            lo = huge(1); hi = 0
            do i = 1,size(m,1)
                if( any(m(i,:,:)) )then
                    lo(1) = min(lo(1), i); hi(1) = max(hi(1), i)
                endif
            end do
            do i = 1,size(m,2)
                if( any(m(:,i,:)) )then
                    lo(2) = min(lo(2), i); hi(2) = max(hi(2), i)
                endif
            end do
            do i = 1,size(m,3)
                if( any(m(:,:,i)) )then
                    lo(3) = min(lo(3), i); hi(3) = max(hi(3), i)
                endif
            end do
        end subroutine brute_force_bounds

    end subroutine test_bounds_from_mask3D

    !---------------- graphene mask ----------------

    ! the three shells nearest each band are excluded, every other shell kept; a band finer than
    ! Nyquist is not in the spectrum and excludes nothing (it used to exclude the three highest
    ! shells). The expected mask is built here by a brute-force nearest-shell search.
    subroutine test_graphene_mask()
        integer, parameter :: BOX         = 160
        real,    parameter :: SMPD        = 0.358 ! Nyquist 0.716 A: all three bands inside
        real,    parameter :: SMPD_COARSE = 0.7   ! Nyquist 1.4 A: only band 1 (2.14 A) inside
        write(*,'(A)') 'test_graphene_mask'
        call check_bands(SMPD, [GRAPHENE_BAND1, GRAPHENE_BAND2], 6, 'two bands inside Nyquist')
        call check_bands(SMPD, [GRAPHENE_BAND1, GRAPHENE_BAND2, GRAPHENE_BAND3], 9, 'three bands inside Nyquist')
        call check_bands(SMPD_COARSE, [GRAPHENE_BAND1, GRAPHENE_BAND2, GRAPHENE_BAND3], 3, 'two bands beyond Nyquist')

    contains

        subroutine check_bands( smpd_here, bands, nexcluded, label )
            real,             intent(in) :: smpd_here, bands(:)
            integer,          intent(in) :: nexcluded
            character(len=*), intent(in) :: label
            real,    allocatable :: res(:), d(:)
            logical, allocatable :: gmask(:), expected(:)
            integer :: n, i, k, loc
            res   = get_resarr(BOX, smpd_here)
            gmask = calc_graphene_mask(BOX, smpd_here, bands)
            n     = size(res)
            call assert_int(n, size(gmask), label//': one mask entry per resolution shell')
            allocate(expected(n), source=.true.)
            allocate(d(n))
            do k = 1,size(bands)
                if( bands(k) < 2.*smpd_here ) cycle
                d = abs(res - bands(k))
                do i = 1,3
                    loc = minloc(d, dim=1)
                    expected(loc) = .false.
                    d(loc) = huge(1.0)
                end do
            end do
            call assert_int(nexcluded, count(.not. gmask), label//': number of excluded shells')
            call assert_true(all(gmask .eqv. expected),    label//': the three shells nearest each band inside Nyquist are excluded')
            if( nexcluded < 3*size(bands) )then
                call assert_true(all(gmask(n-2:n)),        label//': the highest shells are kept when a band lies beyond Nyquist')
            endif
            deallocate(res, gmask, expected, d)
        end subroutine check_bands

    end subroutine test_graphene_mask

    !---------------- disc, transfer2bimg, cos_edge ----------------

    subroutine test_disc_and_cos_edge()
        integer, parameter   :: BOX = 48, EDGE = 4
        real,    parameter   :: RAD = 16.0
        integer, allocatable :: imat(:,:,:)
        type(image)     :: sph
        type(image_bin) :: bsph
        integer         :: npix, c, r
        real            :: v, vprev, sphere_vol
        logical         :: monotone
        write(*,'(A)') 'test_disc_and_cos_edge'
        call sph%disc([BOX,BOX,BOX], 1.0, RAD, npix)
        sphere_vol = 4.0/3.0 * PI * RAD**3
        call assert_true(abs(real(npix) - sphere_vol) < 0.02 * sphere_vol, 'disc: voxel count within 2% of the sphere volume')
        c = BOX/2 + 1
        call assert_real(1.0, sph%get([c,c,c]),               EPS, 'disc: centre voxel is 1')
        call assert_real(1.0, sph%get([c+nint(RAD),c,c]),     EPS, 'disc: voxel on the radius is 1')
        call assert_real(0.0, sph%get([c+nint(RAD)+1,c,c]),   EPS, 'disc: voxel beyond the radius is 0')
        ! transfer to a binary image preserves the count
        call bsph%transfer2bimg(sph)
        call bsph%get_imat(imat)
        call assert_int(npix, sum(imat), 'transfer2bimg preserves the voxel count')
        ! cosine edge: 1 inside, falling to 0 over EDGE voxels outside the surface
        call bsph%cos_edge(EDGE)
        call assert_real(1.0, bsph%get([c,c,c]),             EPS, 'cos_edge: centre stays 1')
        call assert_real(1.0, bsph%get([c+nint(RAD),c,c]),   EPS, 'cos_edge: surface voxel stays 1')
        call assert_real(0.0, bsph%get([c+nint(RAD)+EDGE,c,c]),   EPS, 'cos_edge: value at the fall-off distance is 0')
        call assert_real(0.0, bsph%get([c+nint(RAD)+EDGE+1,c,c]), EPS, 'cos_edge: value beyond the fall-off is 0')
        monotone = .true.
        vprev    = 1.0
        do r = nint(RAD)+1, nint(RAD)+EDGE
            v = bsph%get([c+r,c,c])
            if( v > vprev + EPS ) monotone = .false.
            vprev = v
        end do
        call assert_true(monotone,                                    'cos_edge: values fall monotonically across the edge')
        call assert_real(0.5, bsph%get([c+nint(RAD)+EDGE/2,c,c]), 1.0e-4, 'cos_edge: half way across the edge is 0.5')
        call sph%kill
        call bsph%kill_bimg
        deallocate(imat)
    end subroutine test_disc_and_cos_edge

    !---------------- 2D masks: hard, soft, softavg ----------------

    ! with mskrad and box such that 2*(mskrad+COSMSKHALFWIDTH) < box the soft mask is
    ! 1 for r <= mskrad-COSMSKHALFWIDTH, 0 for r >= mskrad+COSMSKHALFWIDTH, a cosine between
    subroutine test_mask2D_semantics()
        integer, parameter :: BOX    = 64
        real,    parameter :: MSKRAD = 20.0
        type(image) :: img
        integer     :: c, r, rin, rout, i, j
        real        :: v, vprev
        logical     :: ok
        write(*,'(A)') 'test_mask2D_semantics'
        c    = BOX/2 + 1
        rin  = nint(MSKRAD - COSMSKHALFWIDTH)
        rout = nint(MSKRAD + COSMSKHALFWIDTH)
        ! hard mask
        call img%new([BOX,BOX,1], 1.0)
        img = 1.0
        call img%mask2D_hard(MSKRAD)
        call assert_real(1.0, img%get([c,c,1]),                 EPS, 'mask2D_hard: centre is 1')
        call assert_real(1.0, img%get([c+nint(MSKRAD),c,1]),    EPS, 'mask2D_hard: pixel on the radius is 1')
        call assert_real(0.0, img%get([c+nint(MSKRAD)+1,c,1]),  EPS, 'mask2D_hard: pixel beyond the radius is 0')
        call assert_real(0.0, img%get([1,1,1]),                 EPS, 'mask2D_hard: corner is 0')
        call assert_true(symmetric_2d(img, c),                       'mask2D_hard: symmetric about the origin pixel on both axes')
        ! soft mask
        img = 1.0
        call img%mask2D_soft(MSKRAD, backgr=0.0)
        call assert_real(1.0, img%get([c,c,1]),        EPS, 'mask2D_soft: centre is 1')
        call assert_real(1.0, img%get([c+rin,c,1]),    EPS, 'mask2D_soft: pixel at mskrad-halfwidth is 1')
        call assert_real(0.0, img%get([c+rout,c,1]),   EPS, 'mask2D_soft: pixel at mskrad+halfwidth is 0')
        call assert_real(0.0, img%get([1,1,1]),        EPS, 'mask2D_soft: corner is 0')
        ok    = .true.
        vprev = 1.0
        do r = rin, rout
            v = img%get([c+r,c,1])
            if( v > vprev + EPS .or. v < -EPS .or. v > 1.0 + EPS ) ok = .false.
            vprev = v
        end do
        call assert_true(ok,                                              'mask2D_soft: cosine edge is monotone within [0,1]')
        call assert_real(0.5, img%get([c+nint(MSKRAD),c,1]),   1.0e-3, 'mask2D_soft: pixel on the radius is 0.5')
        call assert_true(symmetric_2d(img, c),                'mask2D_soft: symmetric about the origin pixel on both axes')
        ! soft mask with the background estimated and subtracted: a constant image goes to 0 everywhere
        img = 2.0
        call img%mask2D_soft(MSKRAD)
        call assert_real(0.0, img%get([c,c,1]),        1.0e-4, 'mask2D_soft: constant image minus its background is 0')
        ! softavg: outside is filled with the average of the pixels beyond mskrad
        img = 1.0
        do j = 1,BOX
            do i = 1,BOX
                if( real(i-c)**2 + real(j-c)**2 > MSKRAD**2 ) call img%set([i,j,1], 3.0)
            end do
        end do
        call img%mask2D_softavg(MSKRAD)
        call assert_real(1.0, img%get([c,c,1]),        EPS, 'mask2D_softavg: centre is untouched')
        call assert_real(3.0, img%get([1,1,1]),        EPS, 'mask2D_softavg: corner is the outside average')
        call assert_real(3.0, img%get([c+rout,c,1]),   EPS, 'mask2D_softavg: pixel at mskrad+halfwidth is the average')
        v = img%get([c+nint(MSKRAD),c,1])
        call assert_true(v > 1.0 + 1.0e-3 .and. v < 3.0 - 1.0e-3, 'mask2D_softavg: pixel on the radius is blended')
        call img%kill
    end subroutine test_mask2D_semantics

    !---------------- 3D masks: hard, soft, softavg ----------------

    subroutine test_mask3D_semantics()
        integer, parameter :: BOX    = 48
        real,    parameter :: MSKRAD = 12.0
        type(image) :: vol
        integer     :: c, r, rin, rout
        real        :: v, vprev
        logical     :: ok
        write(*,'(A)') 'test_mask3D_semantics'
        c    = BOX/2 + 1
        rin  = nint(MSKRAD - COSMSKHALFWIDTH)
        rout = nint(MSKRAD + COSMSKHALFWIDTH)
        call vol%new([BOX,BOX,BOX], 1.0)
        vol = 1.0
        call vol%mask3D_hard(MSKRAD)
        call assert_real(1.0, vol%get([c,c,c]),                EPS, 'mask3D_hard: centre is 1')
        call assert_real(1.0, vol%get([c,c+nint(MSKRAD),c]),   EPS, 'mask3D_hard: voxel on the radius is 1')
        call assert_real(0.0, vol%get([c,c+nint(MSKRAD)+1,c]), EPS, 'mask3D_hard: voxel beyond the radius is 0')
        call assert_true(symmetric_3d(vol, c),                       'mask3D_hard: symmetric about the origin voxel on all axes')
        vol = 1.0
        call vol%mask3D_soft(MSKRAD, backgr=0.0)
        call assert_real(1.0, vol%get([c,c,c]),       EPS, 'mask3D_soft: centre is 1')
        call assert_real(1.0, vol%get([c,c,c+rin]),   EPS, 'mask3D_soft: voxel at mskrad-halfwidth is 1')
        call assert_real(0.0, vol%get([c,c,c+rout]),  EPS, 'mask3D_soft: voxel at mskrad+halfwidth is 0')
        call assert_real(0.0, vol%get([1,1,1]),       EPS, 'mask3D_soft: corner is 0')
        ok    = .true.
        vprev = 1.0
        do r = rin, rout
            v = vol%get([c,c,c+r])
            if( v > vprev + EPS .or. v < -EPS .or. v > 1.0 + EPS ) ok = .false.
            vprev = v
        end do
        call assert_true(ok, 'mask3D_soft: cosine edge is monotone within [0,1]')
        call assert_true(symmetric_3d(vol, c), 'mask3D_soft: symmetric about the origin voxel on all axes')
        vol = 1.0
        call vol%mask3D_softavg(MSKRAD)
        call assert_real(1.0, vol%get([c,c,c]),   EPS, 'mask3D_softavg: constant volume stays constant inside')
        call assert_real(1.0, vol%get([1,1,1]),   EPS, 'mask3D_softavg: constant volume stays constant outside')
        call vol%kill
    end subroutine test_mask3D_semantics

    !---------------- helpers ----------------

    ! a mask must read the same at +r and -r from the origin pixel c along every axis
    ! (and the same along x and y): this is what the mirrored loops promise
    logical function symmetric_2d( img, c )
        type(image), intent(in) :: img
        integer,     intent(in) :: c
        integer :: r
        symmetric_2d = .true.
        do r = 1, c-2
            if( abs(img%get([c+r,c,1]) - img%get([c-r,c,1])) > EPS ) symmetric_2d = .false.
            if( abs(img%get([c,c+r,1]) - img%get([c,c-r,1])) > EPS ) symmetric_2d = .false.
            if( abs(img%get([c+r,c,1]) - img%get([c,c+r,1])) > EPS ) symmetric_2d = .false.
            if( abs(img%get([c+r,c+r,1]) - img%get([c-r,c-r,1])) > EPS ) symmetric_2d = .false.
        end do
    end function symmetric_2d

    logical function symmetric_3d( vol, c )
        type(image), intent(in) :: vol
        integer,     intent(in) :: c
        integer :: r
        symmetric_3d = .true.
        do r = 1, c-2
            if( abs(vol%get([c+r,c,c]) - vol%get([c-r,c,c])) > EPS ) symmetric_3d = .false.
            if( abs(vol%get([c,c+r,c]) - vol%get([c,c-r,c])) > EPS ) symmetric_3d = .false.
            if( abs(vol%get([c,c,c+r]) - vol%get([c,c,c-r])) > EPS ) symmetric_3d = .false.
            if( abs(vol%get([c+r,c,c]) - vol%get([c,c,c+r])) > EPS ) symmetric_3d = .false.
            if( abs(vol%get([c+r,c+r,c+r]) - vol%get([c-r,c-r,c-r])) > EPS ) symmetric_3d = .false.
        end do
    end function symmetric_3d

    !==================================================================
    ! sub-suite 'binary image'
    !==================================================================

    subroutine run_all_image_bin_tests()
        write(*,'(A)') '**** running all binary image tests ****'
        call test_image_bin_examples()
        call test_ccs_connectivity_3D()
        call test_ccs_connectivity_2D()
        call test_ccs_degenerate()
        call test_morphology()
        call test_cc_bookkeeping()
        call test_cc_voxels()
        call test_measure_ccs()
        call test_erode_radius()
        call test_diameter_cc_3D()
        call test_holes_and_feret()
        call test_fill_holes_boundaries()
    end subroutine run_all_image_bin_tests

    !---------------- the original image_bin examples, with their answers ----------------

    subroutine test_image_bin_examples()
        integer, allocatable :: labels(:,:,:)
        type(image_bin) :: bimg, ccimg
        integer         :: imat(4,4,1), nccs
        write(*,'(A)') 'test_image_bin_examples'
        call bimg%new_bimg([4,4,1], 1.0)
        imat = 0
        imat(1,1,1) = 1
        imat(2,1,1) = 1
        imat(2,3,1) = 1
        imat(4,4,1) = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(3, nccs,                          'find_ccs: three 8-connected components')
        call ccimg%get_imat(labels)
        call assert_int(4, count(labels > 0),             'find_ccs: every set pixel is labelled')
        call assert_int(3, maxval(labels),                'find_ccs: labels run 1..nccs')
        call assert_int(labels(1,1,1), labels(2,1,1),     'find_ccs: adjacent pixels share a label')
        call assert_true(labels(2,3,1) /= labels(2,1,1),  'find_ccs: pixels two apart are separate components')
        call assert_true(labels(4,4,1) /= labels(2,3,1),  'find_ccs: the isolated corner is its own component')
        ! all ones
        imat = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(1, nccs,                          'find_ccs: a full image is one component')
        ! all zeros
        imat = 0
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(0, nccs,                          'find_ccs: an empty image has no components')
        call bimg%kill_bimg
        call ccimg%kill_bimg
        deallocate(labels)
    end subroutine test_image_bin_examples

    !---------------- 26-connectivity in 3D (the regression of the missing axial neighbours) ----------------

    subroutine test_ccs_connectivity_3D()
        integer, parameter   :: N = 7, C = 4
        integer, allocatable :: sz(:)
        type(image_bin) :: bimg, ccimg
        integer         :: imat(N,N,N), nccs, di, dj, dk, nfail
        write(*,'(A)') 'test_ccs_connectivity_3D'
        call bimg%new_bimg([N,N,N], 1.0)
        ! every one of the 26 offsets connects
        nfail = 0
        do dk = -1,1
            do dj = -1,1
                do di = -1,1
                    if( di == 0 .and. dj == 0 .and. dk == 0 ) cycle
                    imat = 0
                    imat(C,C,C)          = 1
                    imat(C+di,C+dj,C+dk) = 1
                    call bimg%set_imat(imat)
                    call bimg%find_ccs(ccimg)
                    call ccimg%get_nccs(nccs)
                    if( nccs /= 1 ) nfail = nfail + 1
                end do
            end do
        end do
        call assert_int(0, nfail, 'find_ccs is 26-connected in 3D (offsets that failed to connect)')
        ! Chebyshev distance 2 stays separate
        nfail = 0
        do dk = -2,2,2
            do dj = -2,2,2
                do di = -2,2,2
                    if( di == 0 .and. dj == 0 .and. dk == 0 ) cycle
                    imat = 0
                    imat(C,C,C)          = 1
                    imat(C+di,C+dj,C+dk) = 1
                    call bimg%set_imat(imat)
                    call bimg%find_ccs(ccimg)
                    call ccimg%get_nccs(nccs)
                    if( nccs /= 2 ) nfail = nfail + 1
                end do
            end do
        end do
        call assert_int(0, nfail, 'find_ccs keeps voxels two steps apart separate (offsets that merged)')
        ! the regression case: a 1x1xN column along z, and the controls along x and y
        imat = 0; imat(C,C,:) = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(1, nccs, 'a 1x1xN column along z is one component')
        sz = ccimg%size_ccs()
        call assert_int(1, size(sz), 'column along z: one component size')
        call assert_int(N, sz(1),    'column along z: N voxels')
        imat = 0; imat(:,C,C) = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(1, nccs, 'a 1x1xN column along x is one component')
        imat = 0; imat(C,:,C) = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(1, nccs, 'a 1x1xN column along y is one component')
        call bimg%kill_bimg
        call ccimg%kill_bimg
        if( allocated(sz) ) deallocate(sz)
    end subroutine test_ccs_connectivity_3D

    !---------------- 8-connectivity in 2D ----------------

    subroutine test_ccs_connectivity_2D()
        integer, parameter :: N = 7, C = 4
        type(image_bin) :: bimg, ccimg
        integer         :: imat(N,N,1), nccs, di, dj, nfail
        write(*,'(A)') 'test_ccs_connectivity_2D'
        call bimg%new_bimg([N,N,1], 1.0)
        nfail = 0
        do dj = -1,1
            do di = -1,1
                if( di == 0 .and. dj == 0 ) cycle
                imat = 0
                imat(C,C,1)       = 1
                imat(C+di,C+dj,1) = 1
                call bimg%set_imat(imat)
                call bimg%find_ccs(ccimg)
                call ccimg%get_nccs(nccs)
                if( nccs /= 1 ) nfail = nfail + 1
            end do
        end do
        call assert_int(0, nfail, 'find_ccs is 8-connected in 2D (offsets that failed to connect)')
        imat = 0
        imat(C,C,1)   = 1
        imat(C+2,C,1) = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(2, nccs, 'find_ccs keeps pixels two apart separate in 2D')
        call bimg%kill_bimg
        call ccimg%kill_bimg
    end subroutine test_ccs_connectivity_2D

    !---------------- degenerate volumes ----------------

    subroutine test_ccs_degenerate()
        integer, parameter   :: N = 5
        integer, allocatable :: sz(:)
        type(image_bin) :: bimg, ccimg
        integer         :: imat(N,N,N), nccs
        write(*,'(A)') 'test_ccs_degenerate'
        call bimg%new_bimg([N,N,N], 1.0)
        imat = 0
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(0, nccs, 'an empty volume has no components')
        imat = 1
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(1, nccs, 'a full volume is one component')
        sz = ccimg%size_ccs()
        call assert_int(N**3, sz(1), 'full volume: N^3 voxels in the component')
        call bimg%kill_bimg
        call ccimg%kill_bimg
        if( allocated(sz) ) deallocate(sz)
    end subroutine test_ccs_degenerate

    !---------------- morphology: dilate, erode, grow_bins ----------------

    ! a 10x10 square: erode strips the outer layer (8x8), dilate puts it back exactly,
    ! dilate once more gives 12x12; grow_bins uses a disc template, so corners are not added
    subroutine test_morphology()
        integer, parameter   :: BOX = 32, SIDE = 10
        integer, allocatable :: imat(:,:,:), imat0(:,:,:)
        type(image_bin) :: bimg
        integer         :: i0
        write(*,'(A)') 'test_morphology'
        i0 = BOX/2 - SIDE/2 + 1
        call bimg%new_bimg([BOX,BOX,1], 1.0)
        allocate(imat0(BOX,BOX,1), source=0)
        imat0(i0:i0+SIDE-1, i0:i0+SIDE-1, 1) = 1
        call bimg%set_imat(imat0)
        call bimg%erode
        call bimg%get_imat(imat)
        call assert_int((SIDE-2)**2, sum(imat),                      'erode: the outer layer is removed')
        call assert_true(all(imat(i0+1:i0+SIDE-2, i0+1:i0+SIDE-2, 1) == 1), 'erode: the interior survives')
        call bimg%dilate
        call bimg%get_imat(imat)
        call assert_int(SIDE**2, sum(imat),                          'dilate after erode restores the square')
        call assert_true(all(imat == imat0),                         'dilate after erode restores it exactly')
        call bimg%dilate
        call bimg%get_imat(imat)
        call assert_int((SIDE+2)**2, sum(imat),                      'dilate adds one layer all round, corners included')
        ! grow_bins(1): a cross template, so the corners are not added
        call bimg%set_imat(imat0)
        call bimg%grow_bins(1)
        call bimg%get_imat(imat)
        call assert_int((SIDE+2)**2 - 4, sum(imat),                  'grow_bins(1) adds one layer without the corners')
        ! grow_bins(2) on a single pixel: the 13-pixel digital disc of radius 2
        imat0 = 0
        imat0(BOX/2, BOX/2, 1) = 1
        call bimg%set_imat(imat0)
        call bimg%grow_bins(2)
        call bimg%get_imat(imat)
        call assert_int(13, sum(imat),                               'grow_bins(2) on a pixel is the digital disc of radius 2')
        call assert_int(1, imat(BOX/2+2, BOX/2, 1),                  'grow_bins(2): two pixels along an axis are in')
        call assert_int(0, imat(BOX/2+2, BOX/2+1, 1),                'grow_bins(2): (2,1) is outside the disc')
        call bimg%kill_bimg
        deallocate(imat, imat0)
    end subroutine test_morphology

    !---------------- connected-component bookkeeping ----------------

    ! three blobs of known size and position: labels, sizes, centres, diameters, and the
    ! elimination/relabelling/extraction routines that the pickers and cavg tools use
    ! get_cc_voxels returns each label's voxels in array element order, the order pack and maxloc see
    subroutine test_cc_voxels()
        integer, parameter   :: NX = 5, NY = 4, NZ = 3, NLAB = 3
        integer, allocatable :: first(:), vox(:,:)
        type(image_bin) :: bimg
        integer         :: imat(NX,NY,NZ), i, j, k, l, iv, nwrong
        write(*,'(A)') 'test_cc_voxels'
        call bimg%new_bimg([NX,NY,NZ], 1.0)
        imat = 0
        imat(2,1,1) = 1; imat(5,4,3) = 1; imat(1,3,2) = 1 ! label 1 scattered over the box
        imat(3:4,2:3,2) = 2 ! label 2: a 2x2 block
        imat(1,1,3) = 4 ! label 4 is above nlabels; label 3 is absent
        call bimg%set_imat(imat)
        call bimg%get_cc_voxels(NLAB, first, vox)
        call assert_int(NLAB+1, size(first),           'get_cc_voxels: nlabels+1 offsets')
        call assert_int(1, first(1),                   'get_cc_voxels: the first label starts at 1')
        call assert_int(7, size(vox,2),                'get_cc_voxels: only labels 1..nlabels are listed')
        call assert_int(3, first(2) - first(1),        'get_cc_voxels: label 1 has 3 voxels')
        call assert_int(4, first(3) - first(2),        'get_cc_voxels: label 2 has 4 voxels')
        call assert_int(0, first(4) - first(3),        'get_cc_voxels: an absent label has none')
        ! every label's list is the brute-force scan in array element order
        nwrong = 0
        do l = 1, NLAB
            iv = first(l)
            do k = 1, NZ
                do j = 1, NY
                    do i = 1, NX
                        if( imat(i,j,k) /= l ) cycle
                        if( iv >= first(l+1) )then
                            nwrong = nwrong + 1
                        else if( any(vox(:,iv) /= [i,j,k]) )then
                            nwrong = nwrong + 1
                        endif
                        iv = iv + 1
                    enddo
                enddo
            enddo
            if( iv /= first(l+1) ) nwrong = nwrong + 1
        enddo
        call assert_int(0, nwrong,                     'get_cc_voxels: lists match the scan in array element order')
        call assert_true(all(vox(:,first(1)) == [2,1,1]), 'get_cc_voxels: label 1 starts at its first voxel in element order')
        call bimg%get_cc_voxels(0, first, vox)
        call assert_int(1, size(first),                'get_cc_voxels: no labels, one offset')
        call assert_int(0, size(vox,2),                'get_cc_voxels: no labels, no voxels')
        call bimg%kill_bimg
    end subroutine test_cc_voxels

    ! measure_ccs gives every component's size, centre and diameter of a label image of many irregular components,
    ! some at the border, bit for bit as size_ccs, masscen_cc and diameter_cc give them one at a time; a 5x5 block
    ! has its centre and the diameter 2*sqrt(8) pixels
    subroutine test_measure_ccs()
        integer, parameter   :: NX = 96, NY = 80
        real,    parameter   :: SMPD = 4.0
        integer, allocatable :: imat(:,:,:), sz(:), sizes(:)
        real,    allocatable :: masscens(:,:), diams(:), r(:,:,:)
        type(image)     :: noise
        type(image_bin) :: bimg, ccimg
        real            :: xy(2), diam
        logical         :: l_same
        integer         :: nccs, l, lab
        write(*,'(A)') 'test_measure_ccs'
        call set_fixed_seed(20261270)
        call noise%new([NX,NY,1], SMPD, wthreads=.false.)
        call noise%gauran(0., 1.)
        r = noise%get_rmat()
        allocate(imat(NX,NY,1), source=0)
        where( r(:NX,:NY,:) > 0.8 ) imat = 1
        imat(40:44, 30:34, 1) = 1 ! a 5x5 block, centre (42,32)
        imat(39,29:35,1) = 0; imat(45,29:35,1) = 0; imat(39:45,29,1) = 0; imat(39:45,35,1) = 0 ! kept apart
        call bimg%new_bimg([NX,NY,1], SMPD)
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call ccimg%measure_ccs(nccs, sizes, masscens, diams)
        sz = ccimg%size_ccs()
        l_same = size(sizes) == nccs .and. nccs > 50
        if( l_same ) l_same = all(sizes == sz)
        do l = 1,nccs
            call ccimg%masscen_cc(l, xy)
            call ccimg%diameter_cc(l, diam)
            l_same = l_same .and. all(masscens(:,l) == xy) .and. diams(l) == diam
        enddo
        call assert_true(l_same, 'measure_ccs: every component as size_ccs, masscen_cc and diameter_cc, bit for bit')
        call ccimg%get_imat(imat)
        lab = imat(42,32,1)
        call assert_int(25, sizes(lab), 'measure_ccs: the block has 25 pixels')
        call assert_real(42.0 - real(NX/2+1), masscens(1,lab), 1.0e-6, 'measure_ccs: the block''s x centre')
        call assert_real(32.0 - real(NY/2+1), masscens(2,lab), 1.0e-6, 'measure_ccs: the block''s y centre')
        call assert_real(2.0 * sqrt(8.0) * SMPD, diams(lab), 1.0e-4, 'measure_ccs: the block''s diameter')
        call noise%kill
        call bimg%kill_bimg
        call ccimg%kill_bimg
    end subroutine test_measure_ccs

    ! erosion with a radius against its definition (the eight-neighbour rule, radius times) on random binary images of
    ! two sizes, at radius 1 and 2; in 3D a 5x5x5 block eroded by one leaves its 3x3x3 core
    subroutine test_erode_radius()
        use simple_test_pick_fixture, only: erode_definition
        integer, allocatable :: imat(:,:,:), expected(:,:)
        real,    allocatable :: r(:,:,:)
        type(image)     :: noise
        type(image_bin) :: bimg
        logical         :: l_same
        integer         :: radius, isz, nx, ny
        write(*,'(A)') 'test_erode_radius'
        l_same = .true.
        do isz = 1,2
            nx = 40 + 13*isz
            ny = 30 + 7*isz
            call set_fixed_seed(20261272 + isz)
            call noise%new([nx,ny,1], 1., wthreads=.false.)
            call noise%gauran(0., 1.)
            r = noise%get_rmat()
            do radius = 1,2
                allocate(imat(nx,ny,1), source=0)
                where( r(:nx,:ny,:) > -0.8 ) imat = 1
                expected = imat(:,:,1)
                call erode_definition(expected, radius)
                call bimg%new_bimg([nx,ny,1], 1.)
                call bimg%set_imat(imat)
                call bimg%erode(radius)
                deallocate(imat)
                call bimg%get_imat(imat)
                l_same = l_same .and. all(imat(:,:,1) == expected)
                deallocate(imat)
            enddo
            call noise%kill
        enddo
        call assert_true(l_same, 'erode: a radius is that many eight-neighbour erosions')
        call bimg%new_bimg([10,10,10], 1.)
        allocate(imat(10,10,10), source=0)
        imat(3:7,3:7,3:7) = 1
        call bimg%set_imat(imat)
        call bimg%erode
        call bimg%get_imat(imat)
        call assert_int(27, sum(imat), 'erode: a 5x5x5 block keeps its 3x3x3 core')
        call assert_true(all(imat(4:6,4:6,4:6) == 1), 'erode: the core is the block''s centre')
        call bimg%kill_bimg
    end subroutine test_erode_radius

    subroutine test_cc_bookkeeping()
        integer, parameter   :: BOX  = 48
        real,    parameter   :: SMPD = 2.0
        integer, allocatable :: imat(:,:,:), sz(:)
        type(image_bin) :: bimg, ccimg
        integer         :: nccs, lab_a, lab_b, lab_c
        real            :: xy(2), diam
        write(*,'(A)') 'test_cc_bookkeeping'
        call bimg%new_bimg([BOX,BOX,1], SMPD)
        allocate(imat(BOX,BOX,1), source=0)
        imat( 5: 6,  5: 6, 1) = 1 ! A: 2x2 = 4 pixels
        imat(10:14, 20:24, 1) = 1 ! B: 5x5 = 25 pixels, centre (12,22)
        imat(30:39, 30:39, 1) = 1 ! C: 10x10 = 100 pixels
        call bimg%set_imat(imat)
        call bimg%find_ccs(ccimg)
        call ccimg%get_nccs(nccs)
        call assert_int(3, nccs, 'find_ccs: three blobs')
        call ccimg%get_imat(imat)
        lab_a = imat(5,5,1); lab_b = imat(12,22,1); lab_c = imat(35,35,1)
        call assert_true(lab_a /= lab_b .and. lab_b /= lab_c .and. lab_a /= lab_c, 'find_ccs: distinct labels')
        sz = ccimg%size_ccs()
        call assert_int(3, size(sz),      'size_ccs: one size per component')
        call assert_int(4,   sz(lab_a),   'size_ccs: blob A')
        call assert_int(25,  sz(lab_b),   'size_ccs: blob B')
        call assert_int(100, sz(lab_c),   'size_ccs: blob C')
        ! centre of mass of B relative to the image centre (box/2+1 = 25)
        call ccimg%masscen_cc(lab_b, xy)
        call assert_real(12.0 - 25.0, xy(1), 1.0e-5, 'masscen_cc: x offset from the image centre')
        call assert_real(22.0 - 25.0, xy(2), 1.0e-5, 'masscen_cc: y offset from the image centre')
        ! diameter of B: twice the farthest pixel from its centre of mass, in Angstroms
        call ccimg%diameter_cc(lab_b, diam)
        call assert_real(2.0 * sqrt(8.0) * SMPD, diam, 1.0e-3, 'diameter_cc: 5x5 block, corner at sqrt(8) pixels')
        ! cc2bin keeps one component as a binary image
        call ccimg%cc2bin(lab_b)
        call ccimg%get_imat(imat)
        call assert_int(25, sum(imat),              'cc2bin: only the chosen component remains')
        call assert_int(1,  maxval(imat),           'cc2bin: as a 0/1 image')
        call assert_int(1,  imat(12,22,1),          'cc2bin: the chosen component is where it was')
        ! order_ccs closes the gaps in the labelling
        imat = 0
        imat( 5: 6,  5: 6, 1) = 3
        imat(10:14, 20:24, 1) = 7
        call ccimg%set_imat(imat)
        call ccimg%order_ccs
        call ccimg%get_imat(imat)
        call assert_int(1, imat(5,5,1),             'order_ccs: the lowest label becomes 1')
        call assert_int(2, imat(12,22,1),           'order_ccs: the next label becomes 2')
        call ccimg%get_nccs(nccs)
        call assert_int(2, nccs,                    'order_ccs: nccs is the number of labels')
        call bimg%kill_bimg
        call ccimg%kill_bimg
        deallocate(imat)
        if( allocated(sz) ) deallocate(sz)
    end subroutine test_cc_bookkeeping

    !---------------- diameter of a component in 3D ----------------

    ! twice the farthest voxel from the component's own centre of mass, for a block well off the first plane
    subroutine test_diameter_cc_3D()
        integer, parameter   :: N    = 40
        real,    parameter   :: SMPD = 2.0
        integer, allocatable :: imat(:,:,:)
        type(image_bin) :: bimg
        real            :: diam
        write(*,'(A)') 'test_diameter_cc_3D'
        call bimg%new_bimg([N,N,N], SMPD)
        allocate(imat(N,N,N), source=0)
        imat(10:14, 20:24, 30:34) = 1 ! 5x5x5 block, centre (12,22,32)
        call bimg%set_imat(imat)
        call bimg%diameter_cc(1, diam)
        call assert_real(2.0 * sqrt(12.0) * SMPD, diam, 1.0e-3, 'diameter_cc: 5x5x5 block, corner at sqrt(12) voxels')
        call bimg%kill_bimg
        deallocate(imat)
    end subroutine test_diameter_cc_3D

    !---------------- hole filling and Feret diameters ----------------

    subroutine test_holes_and_feret()
        integer, parameter   :: BOX = 40
        integer, allocatable :: imat(:,:,:)
        type(image_bin) :: bimg
        real            :: fmin, fmax
        write(*,'(A)') 'test_holes_and_feret'
        call bimg%new_bimg([BOX,BOX,1], 1.0)
        allocate(imat(BOX,BOX,1), source=0)
        ! a square ring: 20x20 with a 10x10 hole
        imat(11:30, 11:30, 1) = 1
        imat(16:25, 16:25, 1) = 0
        call bimg%set_imat(imat)
        call bimg%set_edgecc2background
        call bimg%get_imat(imat)
        call assert_int(400, sum(imat),                       'set_edgecc2background fills the hole')
        call assert_int(1,   imat(20,20,1),                   'set_edgecc2background: the hole centre is foreground')
        call assert_int(0,   imat(1,1,1),                     'set_edgecc2background: the outside stays background')
        ! Feret diameters of a 5 x 21 axis-aligned bar (pixel centres plus one pixel)
        imat = 0
        imat(18:22, 10:30, 1) = 1
        call bimg%set_imat(imat)
        call bimg%feret_minmax(fmin, fmax)
        call assert_real(5.0, fmin, 1.0e-3,                   'feret_minmax: minimum Feret of a 5-wide bar is 5')
        call assert_true(fmax > 21.0 .and. fmax < 21.5,       'feret_minmax: maximum Feret is the bar diagonal (21.4)')
        call bimg%kill_bimg
        deallocate(imat)
    end subroutine test_holes_and_feret

    subroutine test_fill_holes_boundaries()
        integer, parameter   :: BOX = 12
        integer, allocatable :: imat(:,:,:)
        type(image_bin) :: bimg
        write(*,'(A)') 'test_fill_holes_boundaries'
        allocate(imat(BOX,BOX,BOX), source=1)
        imat(4:5,4:5,4:5) = 0
        imat(1,1,1) = 1
        imat(BOX,6,6) = 0
        imat(1,7,7) = 0
        imat(8,8,8) = 0
        imat(9,9,9) = 0
        imat(10,10,10) = 0
        imat(11,11,11) = 0
        imat(12,12,12) = 0
        call bimg%new_bimg([BOX,BOX,BOX], 1.)
        call bimg%set_imat(imat)
        call bimg%set_edgecc2background(all_boundaries=.true.)
        call bimg%get_imat(imat)
        call assert_true(all(imat(4:5,4:5,4:5) == 1), 'hole fill closes enclosed 3D cavity')
        call assert_int(0, imat(BOX,6,6), 'hole fill keeps first disconnected boundary region')
        call assert_int(0, imat(1,7,7), 'hole fill keeps second disconnected boundary region')
        call assert_int(0, imat(8,8,8), 'hole fill keeps a diagonally boundary-connected region')
        call assert_int(1, imat(1,1,1), 'hole fill handles a foreground corner')
        imat = 1
        call bimg%set_imat(imat)
        call bimg%set_edgecc2background(all_boundaries=.true.)
        call bimg%get_imat(imat)
        call assert_true(all(imat == 1), 'hole fill preserves a full mask')
        imat = 0
        call bimg%set_imat(imat)
        call bimg%set_edgecc2background(all_boundaries=.true.)
        call bimg%get_imat(imat)
        call assert_true(all(imat == 0), 'hole fill preserves an empty mask')
        call bimg%kill
        deallocate(imat)
        allocate(imat(BOX,BOX,1), source=0)
        imat(3:10,3:10,1) = 1
        imat(5:8,5:8,1) = 0
        call bimg%new_bimg([BOX,BOX,1], 1.)
        call bimg%set_imat(imat)
        call bimg%set_edgecc2background(all_boundaries=.true.)
        call bimg%get_imat(imat)
        call assert_int(1, imat(6,6,1), 'hole fill closes enclosed 2D cavity')
        call assert_int(0, imat(1,1,1), 'hole fill preserves 2D exterior')
        call bimg%kill
        deallocate(imat)
    end subroutine test_fill_holes_boundaries

end module simple_image_msk_tester
