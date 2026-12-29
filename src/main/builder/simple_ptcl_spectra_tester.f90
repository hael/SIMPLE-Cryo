!@descr: the kept particle spectra: what a later pass takes and what it makes again, their bytes, and the preparation from them
submodule (simple_ptcl_spectra) simple_ptcl_spectra_tester
use simple_test_utils, only: assert_true, assert_false, assert_int, set_fixed_seed
implicit none

integer, parameter :: BOX = 32, CROP = 20, NPASS = 6, NSTK = 2

contains

    module subroutine run_all_ptcl_spectra_tests()
        write(*,'(A)') '**** running all particle spectra tests ****'
        call test_what_is_kept
        call test_sample_that_varies
        call test_particles_that_sit_out
        call test_route_that_asks
        call test_host_takes_a_devices
        call test_both_regions
        call test_refusal_and_bytes
        call test_preparation_from_spectra
    end subroutine run_all_ptcl_spectra_tests

    ! Every particle is kept over an unchanged pass; a particle of another list, place, stack or noise region is made
    ! again alone, a rewritten or renamed stack takes its particles with it, another key all of them
    subroutine test_what_is_kept()
        use simple_syslib, only: del_file, simple_rename
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key, other
        type(string)           :: names(NSTK), renamed(NSTK)
        integer                :: pinds(NPASS), stk(NPASS), place(NPASS), changed(NPASS), i
        logical                :: l_region(NPASS), l_flip(NPASS)
        write(*,'(A)') 'test_what_is_kept'
        names(1) = 'spectra_stack_1.bin'
        names(2) = 'spectra_stack_2.bin'
        call write_bytes(names(1), 100)
        call write_bytes(names(2), 100)
        key%box      = BOX
        key%box_crop = CROP
        key%msk      = [10., 12.]
        pinds    = [3, 5, 8, 9, 12, 14]
        stk      = [1, 1, 1, 2, 2, 2]
        place    = [3, 5, 8, 1, 4, 6]
        l_region = [.true., .false., .false., .true., .false., .false.]
        call pass(key, pinds, stk, place, l_region, names, 0, 'the first pass')
        call pass(key, pinds, stk, place, l_region, names, NPASS, 'an unchanged pass')
        do i = 1, NPASS
            call check_content(pinds(i))
        enddo
        ! another order and two other particles
        call pass(key, [14, 12, 9, 8, 6, 2], [2, 2, 2, 1, 1, 1], [6, 4, 1, 8, 6, 2], &
            &[.false., .false., .true., .false., .false., .false.], names, 4, 'a list that shares four particles')
        call check_content(14)
        call check_content(2)
        call assert_int(0, store%slot(3), 'a particle out of the pass has no slot')
        call pass(key, pinds, stk, place, l_region, names, 4, 'and back')
        ! one noise region
        l_flip    = l_region
        l_flip(2) = .not. l_flip(2)
        call pass(key, pinds, stk, place, l_flip, names, NPASS - 1, 'one particle under the other noise mask')
        ! one place in a stack, one stack index
        changed    = place
        changed(3) = 7
        call pass(key, pinds, stk, changed, l_flip, names, NPASS - 1, 'one particle at another place of its stack')
        call pass(key, pinds, [1, 1, 2, 2, 2, 2], changed, l_flip, names, NPASS - 1, 'one particle in another stack')
        call pass(key, pinds, stk, place, l_flip, names, NPASS - 1, 'and back in its own')
        ! a stack of another size, a stack replaced by a file of the same size, a stack under another name
        call write_bytes(names(2), 101)
        call pass(key, pinds, stk, place, l_flip, names, 3, 'a stack that grew')
        call write_bytes(string('spectra_stack_new.bin'), 101)
        call simple_rename(string('spectra_stack_new.bin'), names(2))
        call pass(key, pinds, stk, place, l_flip, names, 3, 'a stack replaced by one of its size')
        renamed(1) = 'spectra_stack_3.bin'
        renamed(2) = names(2)
        call simple_rename(names(1), renamed(1))
        call pass(key, pinds, stk, place, l_flip, renamed, 3, 'a stack under another name')
        call pass(key, pinds, stk, place, l_flip, renamed, NPASS, 'nothing changed since')
        ! a missing stack
        call del_file(renamed(1))
        call pass(key, pinds, stk, place, l_flip, renamed, 3, 'a stack that is gone')
        call pass(key, pinds, stk, place, l_flip, renamed, 3, 'and still gone')
        ! the key
        other          = key
        other%box_crop = CROP - 2
        call pass(other, pinds, stk, place, l_flip, renamed, 0, 'another crop')
        call pass(key,   pinds, stk, place, l_flip, renamed, 0, 'and back')
        other        = key
        other%msk(2) = 12.5
        call pass(other, pinds, stk, place, l_flip, renamed, 0, 'another noise mask')
        other%l_device = .true.
        call pass(other, pinds, stk, place, l_flip, renamed, 0, 'another route')
        call store%kill
        call assert_false(store%exists(), 'a killed store holds nothing')
        call assert_int(0, store%held(), 'and counts nothing')
        call assert_false(store%has(3), 'and has no particle')
        call store%kill
        call del_file(names(2))

    contains

        ! one pass: nkept spectra are there at its start, the others are put
        subroutine pass( key_here, p, s, at, reg, stacks, nkept, what )
            type(ptcl_spectra_key), intent(in) :: key_here
            integer,                intent(in) :: p(:), s(:), at(:), nkept
            logical,                intent(in) :: reg(:)
            type(string),           intent(in) :: stacks(:)
            character(len=*),       intent(in) :: what
            type(image) :: img
            integer     :: ip, status, nhas
            call store%begin(key_here, p, s, at, reg, stacks, huge(1_int64), status)
            call assert_int(SPECTRA_OK, status, 'the store takes the pass: '//what)
            nhas = 0
            do ip = 1, size(p)
                if( store%has(p(ip)) ) nhas = nhas + 1
                call assert_true(store%region(store%slot(p(ip))) .eqv. reg(ip), 'a slot has its noise region: '//what)
            enddo
            call assert_int(nkept, nhas,         'the spectra a pass finds: '//what)
            call assert_int(nkept, store%held(), 'and counts: '//what)
            do ip = 1, size(p)
                if( store%has(p(ip)) ) cycle
                call mark(img, key_here%box_crop, p(ip))
                call store%put(store%slot(p(ip)), img)
            enddo
            call img%kill
        end subroutine pass

        subroutine check_content( iptcl )
            integer, intent(in) :: iptcl
            type(image) :: img, want
            call mark(want, CROP, iptcl)
            call img%new([CROP,CROP,1], 1.)
            call store%get(store%slot(iptcl), img)
            call assert_true(all(img%get_cmat() == want%get_cmat()), 'a particle finds its own spectrum')
            call img%kill
            call want%kill
        end subroutine check_content

    end subroutine test_what_is_kept

    ! a transform that names its particle
    subroutine mark( img, n, iptcl )
        type(image), intent(inout) :: img
        integer,     intent(in)    :: n, iptcl
        complex, allocatable :: cmat(:,:,:)
        integer :: i
        call img%new([n,n,1], 1.)
        allocate(cmat(n/2+1,n,1))
        cmat = reshape([(cmplx(real(iptcl), real(i)), i=1,size(cmat))], shape(cmat))
        call img%set_ft(.true.)
        call img%set_cmat(cmat)
    end subroutine mark

    subroutine write_bytes( fname, n )
        type(string), intent(in) :: fname
        integer,      intent(in) :: n
        integer :: funit, i
        open(newunit=funit, file=fname%to_char(), access='stream', form='unformatted', status='replace')
        write(funit) [(int(modulo(i, 100), 1), i=1,n)]
        close(funit)
    end subroutine write_bytes

    ! a later sample a little larger or smaller takes the kept spectra over; one much smaller gives the memory back
    subroutine test_sample_that_varies()
        use simple_syslib, only: del_file
        integer, parameter :: NMOST = 560
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(1)
        type(image)            :: img
        integer(int64)         :: bytes
        integer                :: p(NMOST), counts(4), i, k, n, status
        logical                :: l_region(NMOST)
        write(*,'(A)') 'test_sample_that_varies'
        names(1)     = 'spectra_stack_varies.bin'
        call write_bytes(names(1), 100)
        key%box      = BOX
        key%box_crop = CROP
        p            = [(i, i=1,NMOST)]
        l_region     = .false.
        call mark(img, CROP, 1)
        counts = [500, 560, 450, 100]
        do i = 1, size(counts)
            n     = counts(i)
            bytes = store%bytes()
            call store%begin(key, p(:n), p(:n)*0+1, p(:n), l_region(:n), names, huge(1_int64), status)
            select case(i)
                case(1, 4)
                    call assert_int(0, store%held(), 'a first store, or one much too large, is made anew')
                case(2)
                    call assert_int(500, store%held(), 'a sample an eighth larger keeps the spectra it shares')
                case(3)
                    call assert_int(450, store%held(), 'and so does a smaller one')
            end select
            if( i == 4 ) call assert_true(store%bytes() < bytes, 'which gives memory back')
            do k = 1, n
                if( .not. store%has(p(k)) ) call store%put(store%slot(p(k)), img)
            enddo
        enddo
        call img%kill
        call store%kill
        call del_file(names(1))
    end subroutine test_sample_that_varies

    ! A store with room for all its passes draw from keeps the particles a pass leaves out and reads each once; one without
    ! keeps those of its last pass. A stack that changed takes its particles along whether they were in the pass or not
    subroutine test_particles_that_sit_out()
        use simple_syslib, only: del_file
        integer, parameter :: A(3) = [3, 5, 9], B(3) = [8, 12, 14] ! particles past 8 are in the second stack
        integer, parameter :: NPART = 6, NLANE = 12, NSET = 10
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(NSTK)
        integer(int64)         :: narrow
        integer                :: sets(NSET,3), i
        write(*,'(A)') 'test_particles_that_sit_out'
        names(1) = 'spectra_stack_out_1.bin'
        names(2) = 'spectra_stack_out_2.bin'
        call write_bytes(names(1), 100)
        call write_bytes(names(2), 100)
        key%box      = BOX
        key%box_crop = CROP
        call pass(A, NPART, huge(1_int64), 0, 'the first sample')
        call assert_int(NPART, store%room(), 'the store has room for the part')
        call assert_true(store%used_bytes() > 0_int64 .and. store%used_bytes() < store%bytes(), 'and has not used it all')
        call pass(B, NPART, huge(1_int64), 0, 'a sample that shares none')
        call assert_int(0, store%slot(3), 'a particle that sits out has no slot in the pass')
        call pass(A, NPART, huge(1_int64), 3, 'the first sample again')
        call pass(B, NPART, huge(1_int64), 3, 'and the second')
        ! the second stack changes: seen by a pass with 12 and 14, it is gone for 9, which sat that pass out
        call write_bytes(names(2), 101)
        call pass(B, NPART, huge(1_int64), 1, 'a stack that changed')
        call pass(A, NPART, huge(1_int64), 2, 'its particle that sat out the pass that saw it')
        ! it changes while no particle of it is in a pass
        call write_bytes(names(2), 102)
        call pass([3, 8], NPART, huge(1_int64), 2, 'a pass without the changed stack')
        call pass(A, NPART, huge(1_int64), 2, 'the first pass that has it again')
        call store%kill
        call assert_int(0, store%room(), 'a killed store has no room')
        call assert_true(store%used_bytes() == 0_int64, 'and uses nothing')
        ! no room: a budget for a sample alone
        narrow = ptcl_spectra_bytes(CROP, 3, maxval(B))
        call pass(A, NPART, narrow, 0, 'a sample in a small budget')
        call assert_int(3, store%room(), 'the store has room for the sample')
        call pass(B, NPART, narrow, 0, 'the other in a small budget')
        call pass(A, NPART, narrow, 0, 'the first again, which was given up')
        call store%kill
        ! a lane of several parts: 26 slots for three sets of 10, so the third takes the slots of four that sit out
        do i = 1, NSET
            sets(i,:) = [100 + i, 200 + i, 300 + i]
        enddo
        do i = 1, 3
            call pass(sets(:,i), NLANE, huge(1_int64), 0, 'a set of its own')
        enddo
        call pass(sets(:,1), NLANE, huge(1_int64), NSET - 4, 'the set that gave up four slots')
        call store%kill
        call del_file(names(1))
        call del_file(names(2))

    contains

        ! one pass on p: nkept spectra are there at its start, the others are put, and each particle finds its own
        subroutine pass( p, nroom, budget, nkept, what )
            integer,          intent(in) :: p(:), nroom, nkept
            integer(int64),   intent(in) :: budget
            character(len=*), intent(in) :: what
            type(image) :: img, want
            integer     :: ip, status
            logical     :: l_own
            call store%begin(key, p, merge(1, 2, p <= 8), p, [(.false., ip=1,size(p))], names, budget, status, nroom)
            call assert_int(SPECTRA_OK, status, 'the store takes the pass: '//what)
            call assert_int(nkept, store%held(), 'the spectra a pass finds: '//what)
            do ip = 1, size(p)
                if( store%has(p(ip)) ) cycle
                call mark(img, CROP, p(ip))
                call store%put(store%slot(p(ip)), img)
            enddo
            l_own = .true.
            do ip = 1, size(p)
                call mark(want, CROP, p(ip))
                call img%new([CROP,CROP,1], 1.)
                call store%get(store%slot(p(ip)), img)
                l_own = l_own .and. all(img%get_cmat() == want%get_cmat())
            enddo
            call assert_true(l_own, 'every particle finds its own spectrum: '//what)
            call img%kill
            call want%kill
        end subroutine pass

    end subroutine test_particles_that_sit_out

    ! The host takes the spectra of either route, a device those in its own form alone
    subroutine test_route_that_asks()
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(1)
        complex                :: planes(CROP/2+1,CROP,2)
        integer                :: status, iroute
        logical                :: l_device
        write(*,'(A)') 'test_route_that_asks'
        names(1)     = 'no_such_stack.bin'
        planes       = (1., 0.)
        key%box      = BOX
        key%box_crop = CROP
        do iroute = 1, 2
            l_device     = iroute == 2
            key%l_device = l_device
            call store%begin(key, [4, 7], [1, 1], [4, 7], [.false., .false.], names, huge(1_int64), status)
            call store%put_planes([4], planes(:,:,:1))
            call assert_true( store%serves([4], l_device),       'the route that made a spectrum takes it')
            call assert_true( store%serves([4], .false.),        'and so does the host, whoever made it')
            call assert_false(store%serves([4, 7], l_device),    'nor does its own where one particle has none')
            call store%put_planes([7], planes(:,:,:1))
            call assert_true( store%serves([4, 7], l_device),       'all of the particles are there')
            call assert_true( l_device .or. .not. store%serves([4, 7], .true.), 'a device takes none the host made')
        enddo
        call store%kill
    end subroutine test_route_that_asks

    ! A pass of the host keeps the store a device filled and reads its own transforms from it; what it puts there a device
    ! reads in its own form. The device's form is summed here: the transform about the first pixel, in the host's scale
    subroutine test_host_takes_a_devices()
        use simple_syslib, only: del_file
        use simple_rnd,    only: ran3
        integer, parameter :: PINDS(3) = [2, 5, 9]
        real,    parameter :: TOL      = 1.e-6
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(1)
        type(image)            :: img, got
        complex                :: about_corner(CROP/2+1,CROP,3), planes(CROP/2+1,CROP,3)
        real                   :: rmat(CROP,CROP,3), one(CROP,CROP,1)
        integer                :: status, i, ix, iy
        write(*,'(A)') 'test_host_takes_a_devices'
        call set_fixed_seed(20261228)
        names(1) = 'spectra_stack_device.bin'
        call write_bytes(names(1), 100)
        do i = 1, 3
            do iy = 1, CROP
                do ix = 1, CROP
                    rmat(ix,iy,i) = ran3() - 0.5
                enddo
            enddo
            about_corner(:,:,i) = transform_about_corner(rmat(:,:,i))
        enddo
        key%box      = BOX
        key%box_crop = CROP
        key%l_device = .true.
        call store%begin(key, PINDS(:2), [1,1], PINDS(:2), [.false.,.false.], names, huge(1_int64), status)
        call store%put_planes(PINDS(:2), about_corner(:,:,:2))
        ! the host's pass, with one particle more
        key%l_device = .false.
        call store%begin(key, PINDS, [1,1,1], PINDS, [.false.,.false.,.false.], names, huge(1_int64), status)
        call assert_int(2, store%held(), 'the host''s pass keeps what a device made')
        call host_transform(3, img)
        call store%put(store%slot(PINDS(3)), img)
        call got%new([CROP,CROP,1], 1.)
        do i = 1, 3
            call host_transform(i, img)
            call store%get(store%slot(PINDS(i)), got)
            call assert_true(largest_gap(got%get_cmat(), img%get_cmat()) < TOL, 'the host reads its own transform of particle '//&
                &achar(iachar('0') + i))
        enddo
        ! a device's pass again
        key%l_device = .true.
        call store%begin(key, PINDS, [1,1,1], PINDS, [.false.,.false.,.false.], names, huge(1_int64), status)
        call assert_int(3, store%held(), 'a device''s next pass keeps all, the host''s among them')
        call store%get_planes(PINDS, planes)
        call assert_true(all(planes(:,:,:2) == about_corner(:,:,:2)), 'what it made is untouched')
        call assert_true(maxval(abs(planes(:,:,3) - about_corner(:,:,3))) < TOL, 'and what the host put is in its form')
        call img%kill
        call got%kill
        call store%kill
        call del_file(names(1))

    contains

        ! the host's transform of particle ip
        subroutine host_transform( ip, im )
            integer,     intent(in)    :: ip
            type(image), intent(inout) :: im
            one(:,:,1) = rmat(:,:,ip)
            call im%new([CROP,CROP,1], 1.)
            call im%set_rmat(one, .false.)
            call im%fft
        end subroutine host_transform

        real function largest_gap( a, b )
            complex, intent(in) :: a(:,:,:), b(:,:,:)
            largest_gap = maxval(abs(a - b))
        end function largest_gap

        ! the mean over the pixels of r times the wave (h,k) counted from the first pixel, summed in double
        function transform_about_corner( r ) result( f )
            use, intrinsic :: iso_fortran_env, only: real64
            real, intent(in) :: r(CROP,CROP)
            complex :: f(CROP/2+1,CROP)
            real(real64), parameter :: TWOPI8 = 2._real64 * acos(-1._real64)
            complex(real64) :: s
            real(real64)    :: arg
            integer         :: h, k, jx, jy
            do k = 0, CROP - 1
                do h = 0, CROP / 2
                    s = (0._real64, 0._real64)
                    do jy = 0, CROP - 1
                        do jx = 0, CROP - 1
                            arg = -TWOPI8 * real(modulo(h*jx + k*jy, CROP), real64) / real(CROP, real64)
                            s   = s + real(r(jx+1,jy+1), real64) * cmplx(cos(arg), sin(arg), real64)
                        enddo
                    enddo
                    f(h+1,k+1) = cmplx(s / real(CROP**2, real64))
                enddo
            enddo
        end function transform_about_corner

    end subroutine test_host_takes_a_devices

    ! A store of both noise regions holds a particle that changes its region and gives the spectrum of the region announced;
    ! a store of one makes it again. Its size function is what it allocates, and one kind of store does not pass for the other
    subroutine test_both_regions()
        use simple_syslib, only: del_file
        integer, parameter :: PINDS(3) = [2, 5, 9]
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(1)
        type(image)            :: img, other
        complex                :: first(CROP/2+1,CROP,3), second(CROP/2+1,CROP,3), got(CROP/2+1,CROP,3)
        logical                :: l_region(3), l_flip(3)
        integer(int64)         :: need
        integer                :: status, i
        write(*,'(A)') 'test_both_regions'
        names(1) = 'spectra_stack_regions.bin'
        call write_bytes(names(1), 100)
        key%box      = BOX
        key%box_crop = CROP
        key%l_device = .true.
        key%l_both   = .true.
        l_region     = [.false., .true., .false.]
        l_flip       = [.true.,  .true., .false.]
        do i = 1, 3
            first(:,:,i)  = cmplx(real(i), 1.)
            second(:,:,i) = cmplx(real(i), 2.)
        enddo
        need = ptcl_spectra_bytes(CROP, 3, 9, .true.)
        call store%begin(key, PINDS, [1,1,1], PINDS, l_region, names, need, status)
        call assert_int(SPECTRA_OK, status, 'the store of both regions fits its own size')
        call assert_true(store%bytes() == need, 'which is what it allocates')
        call assert_true(store%keeps_both(), 'and it says so')
        ! first is each particle's announced region, second its other one
        call store%put_planes(PINDS, first, second)
        call store%begin(key, PINDS, [1,1,1], PINDS, l_flip, names, need, status)
        call assert_int(3, store%held(), 'a particle that changed its region is held')
        call store%get_planes(PINDS, got)
        call assert_true(all(got(:,:,1) == second(:,:,1)), 'and gives the spectrum of its new region')
        call assert_true(all(got(:,:,2:) == first(:,:,2:)), 'the others those of theirs')
        call store%begin(key, PINDS, [1,1,1], PINDS, l_region, names, need, status)
        call store%get_planes(PINDS, got)
        call assert_true(all(got == first), 'and back')
        key%l_both = .false.
        call store%begin(key, PINDS, [1,1,1], PINDS, l_region, names, need, status)
        call assert_int(0, store%held(), 'a store of one region takes nothing from one of both')
        call store%put_planes(PINDS, first)
        call store%begin(key, PINDS, [1,1,1], PINDS, l_flip, names, need, status)
        call assert_int(2, store%held(), 'and makes a particle again that changed its region')
        ! the host's: 2 was announced in the box's region, then in the molecule's
        key%l_both   = .true.
        key%l_device = .false.
        call store%begin(key, PINDS, [1,1,1], PINDS, l_flip, names, need, status)
        call fill_image((1.,0.), img)
        call fill_image((2.,0.), other)
        do i = 1, 3
            call store%put(store%slot(PINDS(i)), img, other)
        enddo
        call store%begin(key, PINDS, [1,1,1], PINDS, l_region, names, need, status)
        call assert_int(3, store%held(), 'the host''s spectra outlive a change of region too')
        call assert_true(value_of(2) == (2.,0.), 'the one that changed gives the other region''s')
        call assert_true(value_of(5) == (1.,0.) .and. value_of(9) == (1.,0.), 'the others the one put first')
        call img%kill
        call other%kill
        call store%kill
        call del_file(names(1))

    contains

        ! an image of the cropped box whose transform is val everywhere
        subroutine fill_image( val, im )
            complex,     intent(in)    :: val
            type(image), intent(inout) :: im
            complex(c_float_complex), pointer :: cmat(:,:,:)
            call im%new([CROP,CROP,1], 1.)
            call im%get_cmat_ptr(cmat)
            cmat = val
            call im%set_ft(.true.)
        end subroutine fill_image

        ! a sample of the spectrum the store gives for particle iptcl
        complex function value_of( iptcl )
            integer, intent(in) :: iptcl
            type(image) :: im
            complex(c_float_complex), pointer :: cmat(:,:,:)
            call fill_image((0.,0.), im)
            call store%get(store%slot(iptcl), im)
            call im%get_cmat_ptr(cmat)
            value_of = cmat(2,3,1)
            call im%kill
        end function value_of

    end subroutine test_both_regions

    ! a store beyond its budget is empty and says so; the size function is what the store allocates
    subroutine test_refusal_and_bytes()
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(1)
        integer, parameter :: PINDS(3) = [4, 9, 40]
        integer(int64) :: need, held
        integer        :: status, n, nfit
        write(*,'(A)') 'test_refusal_and_bytes'
        names(1)     = 'no_such_stack.bin'
        key%box      = BOX
        key%box_crop = CROP
        need = ptcl_spectra_bytes(CROP, size(PINDS), maxval(PINDS))
        call store%begin(key, PINDS, [1,1,1], PINDS, [.false.,.false.,.false.], names, need, status)
        call assert_int(SPECTRA_OK, status, 'the store fits its own size')
        held = 8_int64 * size(store%spec, kind=int64) + 4_int64 * (size(store%ptcl) + size(store%stk) + size(store%place) + &
            &size(store%l_region) + size(store%l_put) + size(store%slot_of))
        call assert_true(held == need .and. store%bytes() == need, 'the size function is what the store allocates')
        call store%begin(key, PINDS, [1,1,1], PINDS, [.false.,.false.,.false.], names, need - 1_int64, status)
        call assert_int(SPECTRA_OVER_BUDGET, status, 'a store beyond its budget is refused')
        call assert_false(store%exists(), 'and holds nothing')
        call store%kill
        ! the most particles a budget holds: the last count whose store is within it
        call assert_int(3, ptcl_spectra_fit(CROP, 3, 40, need), 'a budget of the store''s size holds its particles')
        call assert_int(2, ptcl_spectra_fit(CROP, 3, 40, need - 1_int64), 'one byte less holds one particle fewer')
        call assert_int(0, ptcl_spectra_fit(CROP, 3, 40, ptcl_spectra_bytes(CROP, 1, 40) - 1_int64), &
            &'a budget below one particle''s store holds none')
        do n = 500, 4000, 3500
            nfit = ptcl_spectra_fit(CROP, n, 2 * n, ptcl_spectra_bytes(CROP, n, 2 * n) / 3_int64)
            call assert_true(nfit > 0 .and. nfit < n, 'a third of a store''s bytes holds a part of its particles')
            call assert_true(ptcl_spectra_bytes(CROP, nfit, 2 * n) <= ptcl_spectra_bytes(CROP, n, 2 * n) / 3_int64 .and. &
                &ptcl_spectra_bytes(CROP, nfit + 1, 2 * n) > ptcl_spectra_bytes(CROP, n, 2 * n) / 3_int64, &
                &'the last count within the budget')
        end do
    end subroutine test_refusal_and_bytes

    ! Kept spectra give what the images give, bit for bit: the shifted alignment transform with and without the
    ! transfer function's sign, for shifts on both sides of the threshold, and the observation; put and taken by a team
    subroutine test_preparation_from_spectra()
        use simple_ctf,             only: ctf
        use simple_memoize_ft_maps, only: memoize_ft_maps, forget_ft_maps
        use simple_rnd,             only: gasdev
        use simple_type_defs,       only: ctfparams, CTFFLAG_YES
        !$ use omp_lib,             only: omp_get_max_threads, omp_set_num_threads
        integer, parameter :: N    = 12
        real,    parameter :: SMPD = 1.3
        type(ptcl_spectra)     :: store
        type(ptcl_spectra_key) :: key
        type(string)           :: names(1)
        type(image), allocatable :: raw(:), direct(:,:), kept(:,:), spec(:)
        logical,     allocatable :: lmsk(:,:,:)
        real    :: rmat(BOX,BOX,1), shvec(2,N)
        logical :: l_same(3,N)
        integer :: i, ix, iy, m, status, nthr_saved, p(N)
        write(*,'(A)') 'test_preparation_from_spectra'
        call set_fixed_seed(20261223)
        nthr_saved = 1
        !$ nthr_saved = omp_get_max_threads()
        !$ call omp_set_num_threads(4)
        allocate(lmsk(BOX,BOX,1), raw(N), direct(3,N), kept(3,N), spec(N))
        do iy = 1, BOX
            do ix = 1, BOX
                lmsk(ix,iy,1) = (ix - BOX/2 - 1)**2 + (iy - BOX/2 - 1)**2 <= 100
            enddo
        enddo
        p = [(2*i, i=1,N)]
        do i = 1, N
            do iy = 1, BOX
                do ix = 1, BOX
                    rmat(ix,iy,1) = 2. + 3. * gasdev()
                enddo
            enddo
            shvec(:,i) = 2. * [gasdev(), gasdev()]
            if( i == 1 ) shvec(:,i) = [4.e-4, -7.e-4]
            call raw(i)%new([BOX,BOX,1], SMPD, wthreads=.false.)
            call raw(i)%set_rmat(rmat, .false.)
            call spec(i)%new([CROP,CROP,1], SMPD, wthreads=.false.)
            do m = 1, 3
                call direct(m,i)%new([CROP,CROP,1], SMPD, wthreads=.false.)
                call kept(m,i)%new([CROP,CROP,1], SMPD, wthreads=.false.)
            enddo
        enddo
        call memoize_ft_maps([CROP,CROP,1], SMPD * real(BOX) / real(CROP))
        names(1)     = 'no_such_stack.bin'
        key%box      = BOX
        key%box_crop = CROP
        call store%begin(key, p, [(1, i=1,N)], p, [(.false., i=1,N)], names, huge(1_int64), status)
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i = 1, N
            call prepare_one(i)
        enddo
        !$omp end parallel do
        call assert_true(all(l_same(1,:)), 'the shifted transform from a kept spectrum is the image''s, bit for bit')
        call assert_true(all(l_same(2,:)), 'and with the transfer function''s sign taken out')
        call assert_true(all(l_same(3,:)), 'and so is the observation')
        call forget_ft_maps
        do i = 1, N
            call raw(i)%kill
            call spec(i)%kill
            do m = 1, 3
                call direct(m,i)%kill
                call kept(m,i)%kill
            enddo
        enddo
        call store%kill
        !$ call omp_set_num_threads(nthr_saved)

    contains

        subroutine prepare_one( i )
            integer, intent(in) :: i
            type(ctf)       :: tfun
            type(ctfparams) :: parms
            type(image)     :: work
            integer         :: j
            parms%ctfflag = CTFFLAG_YES
            parms%smpd    = SMPD * real(BOX) / real(CROP)
            parms%kv      = 300.
            parms%cs      = 2.7
            parms%fraca   = 0.1
            parms%dfx     = 1.2 + 0.1 * real(i)
            parms%dfy     = 1.1 + 0.1 * real(i)
            parms%angast  = 10. * real(i)
            tfun = ctf(parms%smpd, parms%kv, parms%cs, parms%fraca)
            call work%new([BOX,BOX,1], SMPD, wthreads=.false.)
            call work%copy(raw(i))
            call work%norm_noise_fft_clip_shift(lmsk, direct(1,i), shvec(:,i))
            call work%copy(raw(i))
            call work%norm_noise_fft_clip_shift_ctf_flip(lmsk, direct(2,i), shvec(:,i), tfun, parms)
            call work%copy(raw(i))
            call work%norm_noise_fft_clip_shift(lmsk, direct(3,i), [0.,0.])
            call store%put(store%slot(p(i)), direct(3,i))
            call direct(3,i)%ifft
            call store%get(store%slot(p(i)), spec(i))
            call spec(i)%clip_shift(kept(1,i), shvec(:,i))
            call spec(i)%clip_shift_ctf_flip(kept(2,i), shvec(:,i), tfun, parms)
            call store%get(store%slot(p(i)), kept(3,i))
            call kept(3,i)%ifft
            do j = 1, 2
                l_same(j,i) = all(kept(j,i)%get_cmat() == direct(j,i)%get_cmat()) .and. &
                    &kept(j,i)%get_smpd() == direct(j,i)%get_smpd()
            enddo
            l_same(3,i) = all(kept(3,i)%get_rmat() == direct(3,i)%get_rmat())
            call work%kill
        end subroutine prepare_one

    end subroutine test_preparation_from_spectra

end submodule simple_ptcl_spectra_tester
