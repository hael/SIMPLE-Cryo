!@descr: unit tests of simple_pickref, the reference picker: the references and the micrograph stay as given
module simple_pickref_tester
use simple_string,            only: string
use simple_image,             only: image
use simple_pick_mic,          only: pick_mic
use simple_pickref,           only: pickref
use simple_pickref_bank,      only: pickref_bank
use simple_test_pick_fixture, only: make_asymmetric_reference, plant_copies
use simple_test_utils,        only: assert_true, set_fixed_seed
implicit none
private
public :: run_all_pickref_tests

contains

    subroutine run_all_pickref_tests()
        write(*,'(A)') '**** running all pickref tests ****'
        call test_new_keeps_references()
        call test_picks_repeat()
        call test_region_of_interest_team()
        call test_region_of_interest_keeps_off_ice()
    end subroutine run_all_pickref_tests

    ! The banks of the coarse and the fine grid made from three noise references leave the references bit for bit as
    ! given: changed references would make a micrograph's picks depend on the micrographs picked before it.
    subroutine test_new_keeps_references()
        integer, parameter :: NREFS = 3, BOX = 32, MIC_BOX = 128
        real,    parameter :: SMPD = 2.
        type(image)    :: img, refs(NREFS)
        type(pick_mic) :: mic
        type(pickref)  :: coarse, fine
        type(pickref_bank), target      :: bank_coarse, bank_fine
        real,               allocatable :: given(:,:,:,:)
        logical :: l_same
        integer :: i
        write(*,'(A)') 'test_new_keeps_references'
        call set_fixed_seed(20261235)
        call img%new([MIC_BOX, MIC_BOX, 1], SMPD, wthreads=.false.)
        call img%gauran(0., 1.)
        allocate(given(BOX, BOX, 1, NREFS))
        do i = 1, NREFS
            call refs(i)%new([BOX, BOX, 1], SMPD, wthreads=.false.)
            call refs(i)%gauran(0., 1.)
            given(:,:,:,i) = refs(i)%get_rmat()
        enddo
        call mic%new(img, string('noise.mrc'), 'black', backgr=.false.)
        call bank_coarse%new(refs, SMPD, 4.)
        call bank_fine%new(refs, SMPD, 2.)
        call coarse%new(mic, 'optimal', bank_coarse, offset=3)
        call fine%new(mic, 'optimal', bank_fine, offset=1)
        l_same = .true.
        do i = 1, NREFS
            if( refs(i)%is_ft() )then
                l_same = .false.
            else
                l_same = l_same .and. all(refs(i)%get_rmat() == given(:,:,:,i))
            endif
        enddo
        call assert_true(l_same, 'making the banks of two grids leaves the references bit for bit as given')
        call coarse%kill
        call fine%kill
        call bank_coarse%kill
        call bank_fine%kill
        call mic%kill
        call img%kill
        do i = 1, NREFS
            call refs(i)%kill
        enddo
    end subroutine test_new_keeps_references

    ! A micrograph of planted copies picked twice in one process, each time on a coarse and a fine grid, gives the
    ! same positions and scores bit for bit: preparing a grid must leave the micrograph as given, or a micrograph's
    ! picks depend on the grids prepared before it.
    subroutine test_picks_repeat()
        integer, parameter :: REF_BOX = 32, MIC_BOX = 256
        real,    parameter :: SMPD         = 2.
        integer, parameter :: CORNERS(2,4) = reshape([40,40, 150,60, 60,170, 170,170], [2,4])
        type(image)    :: img, refs(1)
        type(pick_mic) :: mic
        type(pickref_bank), target      :: bank_coarse, bank_fine
        integer,            allocatable :: pos(:,:,:)
        real,               allocatable :: scores(:,:)
        integer :: npicks(2), iround
        write(*,'(A)') 'test_picks_repeat'
        call make_asymmetric_reference(refs(1), REF_BOX, SMPD)
        call set_fixed_seed(20261236)
        call plant_copies(img, MIC_BOX, SMPD, 0.02, refs(1), CORNERS)
        call mic%new(img, string('planted.mrc'), 'white', backgr=.false.)
        call bank_coarse%new(refs, SMPD, 4.)
        call bank_fine%new(refs, SMPD, 2.)
        allocate(pos(size(CORNERS,2)*16,2,2), source=-1)
        allocate(scores(size(CORNERS,2)*16,2), source=-1.)
        do iround = 1, 2
            call pick_once(iround)
        enddo
        call assert_true(npicks(1) > 0, 'the planted copies are picked')
        call assert_true(npicks(1) == npicks(2), 'a second pick of the micrograph gives as many picks')
        call assert_true(all(pos(:,:,1) == pos(:,:,2)), 'a second pick of the micrograph gives the same positions')
        call assert_true(all(scores(:,1) == scores(:,2)), 'a second pick of the micrograph gives the same scores')
        call bank_coarse%kill
        call bank_fine%kill
        call mic%kill
        call img%kill
        call refs(1)%kill

    contains

        subroutine pick_once( iround )
            integer, intent(in) :: iround
            type(pickref) :: coarse, fine
            integer, allocatable :: p(:,:)
            real,    allocatable :: s(:)
            integer :: n
            call coarse%new(mic, 'optimal', bank_coarse, offset=3)
            call fine%new(mic, 'optimal', bank_fine, offset=1)
            call coarse%refpick(mic, fine)
            call fine%get_positions(p)
            call fine%get_scores(s)
            n = min(size(s), size(scores,1))
            npicks(iround)          = size(s)
            pos(1:n,:,iround)       = p(1:n,:)
            scores(1:n,iround)      = s(1:n)
            call coarse%kill
            call fine%kill
        end subroutine pick_once

    end subroutine test_picks_repeat

    ! The region of interest at a team of three is that of one thread, flag for flag: the ice of a micrograph at 1 A
    ! whose right half carries a 3.7 A wave, and the carbon of one whose right half is four times as rough; both found
    subroutine test_region_of_interest_team()
        use simple_micproc, only: flag_amorphous_carbon, carbon_draw_scope
        !$ use omp_lib,     only: omp_get_max_threads, omp_set_num_threads
        integer, parameter :: ICE_BOX = 640, COARSE_BOX = 160, CARBON_BOX = 256
        real,    parameter :: SMPD = 1., SMPD_COARSE = 4.
        type(image)    :: img, rough
        type(pick_mic) :: mic
        real, allocatable :: rmat(:,:,:)
        logical :: ice1(COARSE_BOX,COARSE_BOX), ice3(COARSE_BOX,COARSE_BOX)
        logical, allocatable :: carbon1(:,:), carbon3(:,:)
        integer :: x, nthr_prev
        write(*,'(A)') 'test_region_of_interest_team'
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        call set_fixed_seed(20261281)
        call img%new([ICE_BOX, ICE_BOX, 1], SMPD)
        call img%gauran(0., 1.)
        rmat = img%get_rmat()
        do x = ICE_BOX/2+1, ICE_BOX
            rmat(x,:ICE_BOX,1) = rmat(x,:ICE_BOX,1) + 3. * cos(2. * acos(-1.) * real(x) * SMPD / 3.7)
        enddo
        call img%set_rmat(rmat, .false.)
        call mic%new(img, string('ice.mrc'), 'white', backgr=.false.)
        ice1 = .true.
        ice3 = .true.
        !$ call omp_set_num_threads(1)
        call mic%flag_ice(ice1)
        !$ call omp_set_num_threads(3)
        call mic%flag_ice(ice3)
        call assert_true(all(ice1 .eqv. ice3), 'the ice flags of a team of three are those of one thread')
        call assert_true(any(.not. ice1(COARSE_BOX/2+20:,:)) .and. all(ice1(:COARSE_BOX/8,:)), &
            &'the planted wave is flagged as ice and the plain noise is not')
        call rough%new([CARBON_BOX, CARBON_BOX, 1], SMPD_COARSE)
        call rough%gauran(0., 1.)
        rmat = rough%get_rmat()
        rmat(CARBON_BOX/2+1:CARBON_BOX,:CARBON_BOX,1) = 4. * rmat(CARBON_BOX/2+1:CARBON_BOX,:CARBON_BOX,1)
        call rough%set_rmat(rmat, .false.)
        !$ call omp_set_num_threads(1)
        call flag_amorphous_carbon(rough, carbon1, carbon_draw_scope(string('carbon.mrc')))
        !$ call omp_set_num_threads(3)
        call flag_amorphous_carbon(rough, carbon3, carbon_draw_scope(string('carbon.mrc')))
        !$ call omp_set_num_threads(nthr_prev)
        call assert_true(all(carbon1 .eqv. carbon3), 'the carbon flags of a team of three are those of one thread')
        call assert_true(any(.not. carbon1) .and. any(carbon1), 'one of the two textures is flagged as carbon')
        call mic%kill
        call img%kill
        call rough%kill
    end subroutine test_region_of_interest_team

    ! The region of interest keeps the picks off ice. A micrograph of planted copies at 1.6 A is picked with the
    ! region on; the same micrograph under a 3.7 A wave, ice to every tile, gives no pick. The carbon flags must not
    ! undo the ice flags, and the ice band is read at the micrograph's own sampling: at 1 A neither shows. 340 pixels
    ! are 320 on the ice test's grid, whole tiles
    subroutine test_region_of_interest_keeps_off_ice()
        integer, parameter :: REF_BOX = 40, MIC_BOX = 340
        real,    parameter :: SMPD         = 1.6
        integer, parameter :: CORNERS(2,4) = reshape([30,30, 210,50, 60,220, 240,250], [2,4])
        type(image) :: img, refs(1)
        type(pickref_bank), target      :: bank_coarse, bank_fine
        real,               allocatable :: rmat(:,:,:)
        integer :: npicks_clean, npicks_ice, x
        write(*,'(A)') 'test_region_of_interest_keeps_off_ice'
        call make_asymmetric_reference(refs(1), REF_BOX, SMPD)
        call set_fixed_seed(20270101)
        call plant_copies(img, MIC_BOX, SMPD, 1., refs(1), CORNERS)
        call bank_coarse%new(refs, SMPD, 4.)
        call bank_fine%new(refs, SMPD, 2.)
        npicks_clean = npicks_in_region()
        rmat = img%get_rmat()
        do x = 1, MIC_BOX
            rmat(x,:MIC_BOX,1) = rmat(x,:MIC_BOX,1) + 3. * cos(2. * acos(-1.) * real(x) * SMPD / 3.7)
        enddo
        call img%set_rmat(rmat, .false.)
        npicks_ice = npicks_in_region()
        call assert_true(npicks_clean > 0, 'the planted copies are picked with the region of interest on')
        call assert_true(npicks_ice == 0, 'the same micrograph under ice gives no pick')
        call bank_coarse%kill
        call bank_fine%kill
        call img%kill
        call refs(1)%kill

    contains

        integer function npicks_in_region()
            type(pick_mic) :: mic
            type(pickref)  :: coarse, fine
            call mic%new(img, string('region.mrc'), 'white', backgr=.false.)
            call coarse%new(mic, 'optimal', bank_coarse, offset=3, roi=.true.)
            call fine%new(mic, 'optimal', bank_fine, offset=1)
            call coarse%refpick(mic, fine)
            npicks_in_region = fine%get_nboxes()
            call coarse%kill
            call fine%kill
            call mic%kill
        end function npicks_in_region

    end subroutine test_region_of_interest_keeps_off_ice

end module simple_pickref_tester
