!@descr: unit tests of simple_picksegdiam: what a segmentation pick returns on planted micrographs, and the diameters' file
module simple_picksegdiam_tester
use simple_string,            only: string
use simple_fileio,            only: del_file
use simple_image,             only: image
use simple_pick_mic,          only: pick_mic
use simple_picksegdiam,       only: picksegdiam, write_diams_file, read_diams_file, diams_as_written
use simple_defs_pick,         only: SEGPICK_EMPTY, SEGPICK_CARBON, SEGPICK_NO_COMPONENT, SEGPICK_NONE_ACCEPTED, SEGPICK_PICKS
use simple_test_pick_fixture, only: plant_discs, plant_carbon, count_matches
use simple_test_utils,        only: assert_int, assert_true, set_fixed_seed
implicit none
private
public :: run_all_picksegdiam_tests

integer, parameter :: BOX               = 256  ! the planted micrographs' side (pixels of 4 A)
real,    parameter :: SMPD              = 4.
real,    parameter :: MOLDIAM_MAX       = 200. ! the largest diameter picked (A)
integer, parameter :: NDISCS            = 4
real,    parameter :: CENTRES(2,NDISCS) = reshape([64.,64., 190.,70., 70.,188., 186.,186.], [2,NDISCS]) ! pixels, base 0
real,    parameter :: POSITION_TOL      = 2.0  ! pixels: 8 A, two of the segmentation's pixels

contains

    subroutine run_all_picksegdiam_tests()
        write(*,'(A)') '**** running all picksegdiam tests ****'
        call test_outcomes()
        call test_pick_replaces_picks()
        call test_geometry_reuse()
        call test_diams_file()
    end subroutine run_all_picksegdiam_tests

    ! The five things a pick finds, a planted micrograph each: a constant one is empty; carbon over more than 98 % of it
    ! is rejected; carbon over every bright part, but less, leaves no component; discs above the largest diameter are
    ! components none accepted; discs of 80 to 140 A are the picks, one a disc, and lose no pixel to the carbon flags
    subroutine test_outcomes()
        use simple_carbon_flags, only: carbon_flags
        real, parameter :: DIAMS_IN(NDISCS) = [80., 100., 120., 140.], DIAMS_OUT(NDISCS) = [300., 320., 340., 360.]
        type(picksegdiam) :: picker
        type(image)       :: img
        logical, allocatable :: mask(:,:)
        integer :: outcome
        write(*,'(A)') 'test_outcomes'
        call picker%new(MOLDIAM_MAX)
        call img%new([BOX,BOX,1], SMPD, wthreads=.false.)
        img = 1.
        call pick_image(picker, img, 'constant', outcome)
        call assert_int(SEGPICK_EMPTY, outcome, 'a constant micrograph is empty')
        call set_fixed_seed(20270121)
        call plant_carbon(img, 768)
        call pick_image(picker, img, 'carbon', outcome)
        call assert_int(SEGPICK_CARBON, outcome, 'a micrograph of carbon is rejected for carbon')
        call set_fixed_seed(20270133)
        call plant_carbon(img, 512)
        call pick_image(picker, img, 'carbon_partial', outcome)
        call assert_int(SEGPICK_NO_COMPONENT, outcome, 'carbon over every bright part of a micrograph leaves no component')
        call set_fixed_seed(20270112)
        call plant_discs(img, BOX, SMPD, 0.2, 1., CENTRES, DIAMS_OUT)
        call pick_image(picker, img, 'large_discs', outcome)
        call assert_int(SEGPICK_NONE_ACCEPTED, outcome, 'discs above the largest diameter are components none accepted')
        call assert_int(0, picker%get_nboxes(), 'no pick then')
        call set_fixed_seed(20270113)
        call plant_discs(img, BOX, SMPD, 0.2, 1., CENTRES, DIAMS_IN)
        call pick_image(picker, img, 'discs', outcome)
        call assert_int(SEGPICK_PICKS, outcome, 'discs in range are picks')
        call assert_int(NDISCS, picker%get_nboxes(), 'one pick a disc')
        call assert_int(NDISCS, count_matches(real(picker%get_centres()), CENTRES, POSITION_TOL),&
            &'every pick is on a distinct disc')
        call flag_discs(img, mask)
        call assert_true(all(mask), 'a micrograph without carbon loses no pixel to the carbon flags')
        call picker%kill
        call picker%kill
        call img%kill

    contains

        ! the carbon flags of img as the picker computes them: its background subtracted, at the segmentation's sampling
        subroutine flag_discs( img, mask )
            type(image),          intent(in)  :: img
            logical, allocatable, intent(out) :: mask(:,:)
            type(pick_mic)     :: mic
            type(image)        :: shrunk
            type(carbon_flags) :: carbon
            integer            :: ldim(3)
            call mic%new('black', backgr=.true.)
            call mic%load(img, string('discs.mrc'))
            call mic%resample(SMPD, shrunk)
            ldim = shrunk%get_ldim()
            allocate(mask(ldim(1),ldim(2)))
            call carbon%new(ldim(1:2), shrunk%get_smpd())
            call carbon%flag(shrunk, string('discs.mrc'), mask)
            call carbon%kill
            call mic%kill
            call shrunk%kill
        end subroutine flag_discs

    end subroutine test_outcomes

    ! A pick replaces the last pick's picks: discs picked, then a constant micrograph, leave none
    subroutine test_pick_replaces_picks()
        type(picksegdiam) :: picker
        type(image)       :: img
        integer           :: outcome
        write(*,'(A)') 'test_pick_replaces_picks'
        call picker%new(MOLDIAM_MAX)
        call set_fixed_seed(20270113)
        call plant_discs(img, BOX, SMPD, 0.2, 1., CENTRES, [80., 100., 120., 140.])
        call pick_image(picker, img, 'discs', outcome)
        call img%new([BOX,BOX,1], SMPD, wthreads=.false.)
        img = 1.
        call pick_image(picker, img, 'constant', outcome)
        call assert_int(SEGPICK_EMPTY, outcome, 'the constant micrograph after the discs is empty')
        call assert_int(0, picker%get_nboxes(), 'an empty micrograph after one with picks leaves no diameter')
        call assert_int(0, size(picker%get_centres(),2), 'and no centre')
        call picker%kill
        call img%kill
    end subroutine test_pick_replaces_picks

    ! The state of a geometry serves its micrographs and is made anew for another: one picker and one micrograph
    ! take a micrograph rejected for carbon, then discs of its size (the small micrograph's, three by three), then discs
    ! of another size; each disc micrograph gives the picks of a fresh picker
    subroutine test_geometry_reuse()
        integer, parameter :: NTILES = 3, BOX_CARBON = NTILES * BOX ! pixels: the micrograph rejected for carbon
        real,    parameter :: DIAMS(NDISCS) = [80., 100., 120., 140.]
        type(picksegdiam) :: picker, fresh_big, fresh_small
        type(pick_mic)    :: mic
        type(image)       :: carbon_mic, big_discs, small_discs
        real              :: big_centres(2,NDISCS*NTILES**2), big_diams(NDISCS*NTILES**2)
        integer           :: outcome, i, j, k
        write(*,'(A)') 'test_geometry_reuse'
        k = 0
        do j = 0,NTILES-1
            do i = 0,NTILES-1
                big_centres(:,k+1:k+NDISCS) = CENTRES + spread(real([i*BOX, j*BOX]), 2, NDISCS)
                big_diams(k+1:k+NDISCS)     = DIAMS
                k = k + NDISCS
            enddo
        enddo
        call set_fixed_seed(20270121)
        call plant_carbon(carbon_mic, BOX_CARBON)
        call set_fixed_seed(20270161)
        call plant_discs(big_discs, BOX_CARBON, SMPD, 0.2, 1., big_centres, big_diams)
        call set_fixed_seed(20270113)
        call plant_discs(small_discs, BOX, SMPD, 0.2, 1., CENTRES, DIAMS)
        call fresh_big%new(MOLDIAM_MAX)
        call pick_image(fresh_big, big_discs, 'big', outcome)
        call assert_int(size(big_diams), fresh_big%get_nboxes(),&
            &'a fresh picker picks as many as the large micrograph''s discs')
        call fresh_small%new(MOLDIAM_MAX)
        call pick_image(fresh_small, small_discs, 'small', outcome)
        call picker%new(MOLDIAM_MAX)
        call mic%new('black', backgr=.true.)
        call pick_held(carbon_mic, 'carbon')
        call assert_int(SEGPICK_CARBON, outcome, 'the micrograph of carbon is rejected')
        call pick_held(big_discs, 'big')
        call assert_true(same_picks(picker, fresh_big), 'discs after a rejection of their size are a fresh picker''s')
        call pick_held(small_discs, 'small')
        call assert_true(same_picks(picker, fresh_small), 'discs of another size are a fresh picker''s')
        call picker%kill
        call fresh_big%kill
        call fresh_small%kill
        call mic%kill
        call carbon_mic%kill
        call big_discs%kill
        call small_discs%kill

    contains

        subroutine pick_held( img, name )
            type(image),      intent(in) :: img
            character(len=*), intent(in) :: name
            call mic%load(img, string(name//'.mrc'))
            call picker%pick(mic, outcome)
        end subroutine pick_held

        logical function same_picks( a, b )
            type(picksegdiam), intent(in) :: a, b
            integer, allocatable :: ca(:,:), cb(:,:)
            real,    allocatable :: da(:), db(:)
            ca = a%get_centres()
            cb = b%get_centres()
            da = a%get_diameters()
            db = b%get_diameters()
            same_picks = size(da) == size(db)
            if( same_picks ) same_picks = all(ca == cb)
            if( same_picks ) same_picks = all(da == db)
        end function same_picks

    end subroutine test_geometry_reuse

    ! The diameters' file: its reader gives back the centres written, for an even and an odd box, and the diameters to
    ! the 0.1 A of the file, those diams_as_written gives; without a pick the file is made and reads as none
    subroutine test_diams_file()
        character(len=*), parameter   :: FNAME    = 'tmp_simple_picksegdiam_tester_diams.txt'
        integer,          parameter   :: BOXES(2) = [64, 65]
        integer,          parameter   :: C(2,3)   = reshape([100,200, 0,5, 3000,17], [2,3])
        real,             parameter   :: D(3)     = [95.04, 123.456, 7.25]
        integer,          allocatable :: centres(:,:)
        real,             allocatable :: diams(:), written(:)
        integer :: ib
        write(*,'(A)') 'test_diams_file'
        do ib = 1,size(BOXES)
            call write_diams_file(string(FNAME), C, D, BOXES(ib))
            call read_diams_file(string(FNAME), centres, diams)
            call assert_true(all(centres == C), 'the centres written are read back')
            written = diams_as_written(D)
            call assert_true(all(diams == written) .and. all(abs(diams - D) <= 0.05 + 1.e-5),&
                &'the diameters are read back to 0.1 A, as diams_as_written gives them')
        enddo
        call write_diams_file(string(FNAME), reshape([integer ::], [2,0]), [real ::], 64)
        call read_diams_file(string(FNAME), centres, diams)
        call assert_true(size(diams) == 0 .and. size(centres,2) == 0, 'a file without a pick reads as none')
        call del_file(FNAME)
    end subroutine test_diams_file

    ! picker's pick of img in memory, named name, its background subtracted as the pickers subtract it
    subroutine pick_image( picker, img, name, outcome )
        type(picksegdiam), intent(inout) :: picker
        type(image),       intent(in)    :: img
        character(len=*),  intent(in)    :: name
        integer,           intent(out)   :: outcome
        type(pick_mic) :: mic
        call mic%new('black', backgr=.true.)
        call mic%load(img, string(name//'.mrc'))
        call picker%pick(mic, outcome)
        call mic%kill
    end subroutine pick_image

end module simple_picksegdiam_tester
