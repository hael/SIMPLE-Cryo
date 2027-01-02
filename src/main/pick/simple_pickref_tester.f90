!@descr: unit tests of simple_pickref, the reference picker: the references and the micrograph stay as given, the fine
! search's neighbourhoods, the cap and the merge of competing pickers
submodule (simple_pickref) simple_pickref_tester
use simple_test_pick_fixture, only: make_asymmetric_reference, plant_copies
use simple_test_utils,        only: assert_true, set_fixed_seed
implicit none

contains

    module subroutine run_all_pickref_tests()
        write(*,'(A)') '**** running all pickref tests ****'
        call test_new_keeps_references()
        call test_picks_repeat()
        call test_region_of_interest_team()
        call test_carbon_not_square()
        call test_region_of_interest_keeps_off_ice()
        call test_geometry_reuse()
        call test_fine_neighbourhoods()
        call test_cap()
        call test_multiref_merge()
    end subroutine run_all_pickref_tests

    ! The banks of the coarse and the fine grid made from three noise references leave the references bit for bit as
    ! given: changed references would make a micrograph's picks depend on the micrographs picked before it.
    subroutine test_new_keeps_references()
        integer, parameter :: NREFS = 3, BOX = 32, MIC_BOX = 128
        real,    parameter :: SMPD = 2.
        type(image)        :: img, refs(NREFS)
        type(pick_mic)     :: mic
        type(pickref)      :: picker
        type(pickref_bank) :: bank_coarse, bank_fine
        real, allocatable :: given(:,:,:,:)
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
        call mic%new('black', backgr=.false.)
        call mic%load(img, string('noise.mrc'))
        call bank_coarse%new(refs, SMPD, 4.)
        call bank_fine%new(refs, SMPD, 2.)
        call picker%new('optimal')
        call picker%pick(mic, bank_coarse, bank_fine)
        l_same = .true.
        do i = 1, NREFS
            if( refs(i)%is_ft() )then
                l_same = .false.
            else
                l_same = l_same .and. all(refs(i)%get_rmat() == given(:,:,:,i))
            endif
        enddo
        call assert_true(l_same, 'making the banks of two grids leaves the references bit for bit as given')
        call picker%kill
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
        type(image)        :: img, refs(1)
        type(pick_mic)     :: mic
        type(pickref_bank) :: bank_coarse, bank_fine
        integer, allocatable :: pos(:,:,:)
        real,    allocatable :: scores(:,:)
        integer :: npicks(2), iround
        write(*,'(A)') 'test_picks_repeat'
        call make_asymmetric_reference(refs(1), REF_BOX, SMPD)
        call set_fixed_seed(20261236)
        call plant_copies(img, MIC_BOX, SMPD, 0.02, refs(1), CORNERS)
        call mic%new('white', backgr=.false.)
        call mic%load(img, string('planted.mrc'))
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
            type(pickref) :: picker
            integer       :: n
            call picker%new('optimal')
            call picker%pick(mic, bank_coarse, bank_fine)
            n = min(size(picker%pick_scores), size(scores,1))
            npicks(iround)     = size(picker%pick_scores)
            pos(1:n,:,iround)  = picker%picks(1:n,:)
            scores(1:n,iround) = picker%pick_scores(1:n)
            call picker%kill
        end subroutine pick_once

    end subroutine test_picks_repeat

    ! The region of interest at a team of three is that of one thread, flag for flag: the ice of a micrograph at 1 A
    ! whose right half carries a 3.7 A wave, and the carbon of one whose right half is four times as rough; both found
    subroutine test_region_of_interest_team()
        use simple_carbon_flags, only: carbon_flags
        !$ use omp_lib,          only: omp_get_max_threads, omp_set_num_threads
        integer, parameter :: ICE_BOX = 640, COARSE_BOX = 160, CARBON_BOX = 256
        real,    parameter :: SMPD = 1., SMPD_COARSE = 4.
        type(image)        :: img, rough
        type(pick_mic)     :: mic
        type(carbon_flags) :: carbon
        real, allocatable :: rmat(:,:,:)
        logical :: ice1(COARSE_BOX,COARSE_BOX), ice3(COARSE_BOX,COARSE_BOX)
        logical :: carbon1(CARBON_BOX,CARBON_BOX), carbon3(CARBON_BOX,CARBON_BOX)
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
        call mic%new('white', backgr=.false.)
        call mic%load(img, string('ice.mrc'))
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
        call carbon%new([CARBON_BOX, CARBON_BOX], SMPD_COARSE)
        call carbon%flag(rough, string('carbon.mrc'), carbon1)
        !$ call omp_set_num_threads(3)
        call carbon%flag(rough, string('carbon.mrc'), carbon3)
        !$ call omp_set_num_threads(nthr_prev)
        call carbon%kill
        call assert_true(all(carbon1 .eqv. carbon3), 'the carbon flags of a team of three are those of one thread')
        call assert_true(any(.not. carbon1) .and. any(carbon1), 'one of the two textures is flagged as carbon')
        call mic%kill
        call img%kill
        call rough%kill
    end subroutine test_region_of_interest_team

    ! The carbon flags of a micrograph wider than high follow its textures, a band of columns or of rows four times as
    ! rough: the rough one nearly whole, no plain pixel further than a patch from it, a team of three as one thread
    subroutine test_carbon_not_square()
        integer, parameter :: NX = 384, NY = 256, X_ROUGH = 256, Y_ROUGH = 160 ! pixels of 4 A; rough beyond
        integer, parameter :: PATCH = 32                                       ! the flags' cells (pixels)
        write(*,'(A)') 'test_carbon_not_square'
        call check_band(.true.,  'a band of columns')
        call check_band(.false., 'a band of rows')

    contains

        subroutine check_band( l_columns, what )
            use simple_carbon_flags, only: carbon_flags
            !$ use omp_lib,          only: omp_get_max_threads, omp_set_num_threads
            logical,          intent(in) :: l_columns
            character(len=*), intent(in) :: what
            type(image)        :: rough
            type(carbon_flags) :: carbon
            real, allocatable :: rmat(:,:,:)
            logical :: carbon1(NX,NY), carbon3(NX,NY), rough_px(NX,NY), far_px(NX,NY)
            real    :: share_rough
            integer :: nthr_prev
            nthr_prev = 1
            !$ nthr_prev = omp_get_max_threads()
            rough_px = .false.
            far_px   = .false.
            if( l_columns )then
                rough_px(X_ROUGH+1:,:)      = .true.
                far_px(:X_ROUGH-PATCH,:)    = .true.
            else
                rough_px(:,Y_ROUGH+1:)      = .true.
                far_px(:,:Y_ROUGH-PATCH)    = .true.
            endif
            call set_fixed_seed(20270151)
            call rough%new([NX, NY, 1], 4.)
            call rough%gauran(0., 1.)
            rmat = rough%get_rmat()
            where( rough_px ) rmat(:,:,1) = 4. * rmat(:,:,1)
            call rough%set_rmat(rmat, .false.)
            !$ call omp_set_num_threads(1)
            call carbon%new([NX, NY], 4.)
            call carbon%flag(rough, string('wide.mrc'), carbon1)
            !$ call omp_set_num_threads(3)
            call carbon%flag(rough, string('wide.mrc'), carbon3)
            !$ call omp_set_num_threads(nthr_prev)
            call carbon%kill
            call assert_true(all(carbon1 .eqv. carbon3), what//': a team of three flags as one thread')
            share_rough = real(count(.not. carbon1 .and. rough_px)) / real(count(rough_px))
            call assert_true(share_rough >= 0.9 .and. .not. any(.not. carbon1 .and. far_px),&
                &what//': the rough texture is flagged, the plain one beyond a patch from it not')
            call rough%kill
        end subroutine check_band

    end subroutine test_carbon_not_square

    ! The region of interest keeps the picks off ice. A micrograph of planted copies at 1.6 A is picked with the
    ! region on; the same micrograph under a 3.7 A wave, ice to every tile, gives no pick. The carbon flags must not
    ! undo the ice flags, and the ice band is read at the micrograph's own sampling: at 1 A neither shows. 340 pixels
    ! are 320 on the ice test's grid, whole tiles
    subroutine test_region_of_interest_keeps_off_ice()
        integer, parameter :: REF_BOX = 40, MIC_BOX = 340
        real,    parameter :: SMPD         = 1.6
        integer, parameter :: CORNERS(2,4) = reshape([30,30, 210,50, 60,220, 240,250], [2,4])
        type(image)        :: img, refs(1)
        type(pickref_bank) :: bank_coarse, bank_fine
        real, allocatable :: rmat(:,:,:)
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
            type(pickref)  :: picker
            call mic%new('white', backgr=.false.)
            call mic%load(img, string('region.mrc'))
            call picker%new('optimal', roi=.true.)
            call picker%pick(mic, bank_coarse, bank_fine)
            npicks_in_region = picker%get_nboxes()
            call picker%kill
            call mic%kill
        end function npicks_in_region

    end subroutine test_region_of_interest_keeps_off_ice

    ! One picker and one micrograph kept over a job, the region of interest on, pick as a fresh picker bit for bit: copies,
    ! the same half and whole under ice (no pick, none left of the last), others, a larger micrograph, other references;
    ! the geometry is built at the first and the last two. The thumbnail's filter changes the kept image between picks
    subroutine test_geometry_reuse()
        integer, parameter :: REF_BOX = 40, BOX2 = 48, MIC_BOX = 340, MIC_BOX2 = 420
        real,    parameter :: SMPD         = 1.6
        integer, parameter :: CORNERS(2,4) = reshape([30,30, 210,50, 60,220, 240,250], [2,4])
        integer, parameter :: OTHERS(2,3)  = reshape([100,40, 40,140, 200,200], [2,3])
        type(image)        :: copies, half, ice, other, large, refs(1), refs2(2)
        type(pickref_bank) :: bank, bank_fine, bank2, bank2_fine
        type(pick_mic)     :: mic
        type(pickref)      :: picker
        real, allocatable :: rmat(:,:,:)
        integer :: x, counts(2)
        write(*,'(A)') 'test_geometry_reuse'
        call make_asymmetric_reference(refs(1), REF_BOX, SMPD)
        call make_asymmetric_reference(refs2(1), BOX2, SMPD)
        call make_asymmetric_reference(refs2(2), BOX2, SMPD)
        call refs2(2)%rtsq(90., 0., 0.)
        call set_fixed_seed(20270107)
        call plant_copies(copies, MIC_BOX,  SMPD, 1., refs(1), CORNERS)
        call plant_copies(other,  MIC_BOX,  SMPD, 1., refs(1), OTHERS)
        call plant_copies(large,  MIC_BOX2, SMPD, 1., refs(1), CORNERS)
        rmat = copies%get_rmat()
        do x = MIC_BOX, 1, -1
            rmat(x,:MIC_BOX,1) = rmat(x,:MIC_BOX,1) + 3. * cos(2. * acos(-1.) * real(x) * SMPD / 3.7)
            if( x == MIC_BOX/2 + 1 )then
                call half%new([MIC_BOX, MIC_BOX, 1], SMPD)
                call half%set_rmat(rmat, .false.)
            endif
        enddo
        call ice%new([MIC_BOX, MIC_BOX, 1], SMPD)
        call ice%set_rmat(rmat, .false.)
        call bank%new(refs, SMPD, 4.)
        call bank_fine%new(refs, SMPD, 2.)
        call bank2%new(refs2, SMPD, 4.)
        call bank2_fine%new(refs2, SMPD, 2.)
        call mic%new('white', backgr=.false.)
        call picker%new('optimal', roi=.true.)
        call pick_as_fresh(copies, bank,  bank_fine,  .true.,  'the first micrograph')
        call pick_as_fresh(half,   bank,  bank_fine,  .true.,  'a micrograph half under ice')
        call pick_as_fresh(ice,    bank,  bank_fine,  .false., 'a micrograph under ice')
        call pick_as_fresh(other,  bank,  bank_fine,  .true.,  'a micrograph after one without picks')
        call pick_as_fresh(large,  bank,  bank_fine,  .true.,  'a larger micrograph')
        call pick_as_fresh(large,  bank2, bank2_fine, .true.,  'other references')
        counts = picker%get_geometry_builds()
        call assert_true(all(counts == [3, 6]), 'the geometry is built at a new size or new references alone')
        call picker%kill
        call picker%kill
        call mic%kill
        call bank%kill
        call bank_fine%kill
        call bank2%kill
        call bank2_fine%kill
        call copies%kill
        call half%kill
        call ice%kill
        call other%kill
        call large%kill
        call refs(1)%kill
        call refs2(1)%kill
        call refs2(2)%kill

    contains

        ! img picked by the kept picker and by a fresh one, its name alike
        subroutine pick_as_fresh( img, bank_coarse, bank_fine, l_picks, what )
            type(image),        intent(in)    :: img
            type(pickref_bank), intent(inout) :: bank_coarse, bank_fine
            logical,            intent(in)    :: l_picks
            character(len=*),   intent(in)    :: what
            type(pick_mic) :: mic_fresh
            type(pickref)  :: fresh
            logical        :: l_same
            call mic%load(img, string('reuse.mrc'))
            call picker%pick(mic, bank_coarse, bank_fine)
            call picker%cascade%denoise(picker%mic_copy)
            call mic_fresh%new('white', backgr=.false.)
            call mic_fresh%load(img, string('reuse.mrc'))
            call fresh%new('optimal', roi=.true.)
            call fresh%pick(mic_fresh, bank_coarse, bank_fine)
            l_same = size(picker%pick_scores) == size(fresh%pick_scores)
            if( l_same ) l_same = all(picker%picks == fresh%picks) .and. all(picker%pick_scores == fresh%pick_scores)
            call assert_true(l_same, what//' gives a fresh picker''s picks and scores')
            call assert_true((size(fresh%pick_scores) > 0) .eqv. l_picks, what//': picks as planted')
            call assert_true(all(picker%l_mic_mask .eqv. fresh%l_mic_mask), what//': a fresh picker''s region of interest')
            call fresh%kill
            call mic_fresh%kill
        end subroutine pick_as_fresh

    end subroutine test_geometry_reuse

    ! The fine search's neighbourhoods on a grid of 0 to 40 by 0 to 30, reach 6 pixels. Candidates: a peak's are every
    ! position within reach, by column, then row; a peak at a corner keeps those on the grid alone; two peaks 4 pixels
    ! apart each score their whole neighbourhood, the shared positions twice. Winners: the first of equal scores in a
    ! neighbourhood; two peaks winning one position give one pick with the later peak's score; a neighbourhood of no
    ! valid window (-1 everywhere) gives none, and the others their picks, by row, then column
    subroutine test_fine_neighbourhoods()
        integer, parameter :: NX = 40, NY = 30
        real,    parameter :: REACH      = 6.
        integer, parameter :: PEAKS(3,2) = reshape([20, 24, 2,  10, 10, 29], [3,2])
        type(pickref) :: picker
        integer, allocatable :: cands(:,:), first(:), picks(:,:)
        real,    allocatable :: scores(:), pick_scores(:)
        logical :: l_ok
        integer :: i_tie1, i_tie2, i_shared1, i_shared2
        write(*,'(A)') 'test_fine_neighbourhoods'
        call picker%fine_candidates(PEAKS, REACH, NX, NY, cands, first)
        ! 13 by 13 around (20,10) and (24,10); at the corner (2,29) columns 0 to 8 and rows 23 to 30
        l_ok = all(first == [1, 170, 339, 411])
        if( l_ok ) l_ok = all(cands(1,:) == [14,4]) .and. all(cands(2,:) == [14,5]) .and. all(cands(14,:) == [15,4])
        if( l_ok ) l_ok = all(cands(339,:) == [0,23]) .and. all(cands(410,:) == [8,30])
        call assert_true(l_ok, 'a peak''s candidates are its neighbourhood by column, then row')
        call assert_true(all(cands >= 0) .and. all(cands(:,1) <= NX) .and. all(cands(:,2) <= NY),&
            &'a peak at a corner keeps the candidates on the grid alone')
        call assert_true(count(cands(:,1) == 22 .and. cands(:,2) == 10) == 2,&
            &'two peaks 4 pixels apart score the positions they share each')
        ! the scores: low everywhere; peak 1 a tie at (16,12) and (17,5), the first of them (16,12) in its order; peaks 1
        ! and 2 win (22,10) together, scored a last bit apart; peak 3's neighbourhood no valid window
        allocate(scores(size(cands,1)), source=0.1)
        i_tie1    = index_of(1, 16, 12)
        i_tie2    = index_of(1, 17, 5)
        i_shared1 = index_of(1, 22, 10)
        i_shared2 = index_of(2, 22, 10)
        scores(i_tie1)    = 0.5
        scores(i_tie2)    = 0.5
        scores(i_shared1) = 0.7
        scores(i_shared2) = nearest(0.7, 1.)
        scores(first(3):first(4)-1) = -1.
        call picker%fine_winners(cands, first, scores, picks, pick_scores)
        ! peak 1 wins (22,10) at 0.7 over the tie; so does peak 2: one pick, its score peak 2's
        call assert_true(size(pick_scores) == 1, 'two peaks winning one position give one pick; no valid window, none')
        if( size(pick_scores) == 1 )then
            call assert_true(all(picks(1,:) == [22,10]) .and. pick_scores(1) == nearest(0.7, 1.),&
                &'the pick two peaks share has the later peak''s score')
        endif
        ! without the shared winner: peak 1's tie, peak 2's best its own, by row then column
        scores(i_shared1) = 0.1
        scores(i_shared2) = 0.1
        scores(index_of(2, 28, 6)) = 0.6
        call picker%fine_winners(cands, first, scores, picks, pick_scores)
        l_ok = size(pick_scores) == 2
        if( l_ok ) l_ok = all(picks(1,:) == [28,6]) .and. all(picks(2,:) == [16,12])
        call assert_true(l_ok, 'of equal scores in a neighbourhood the first in its order wins; picks by row, then column')
        call picker%kill

    contains

        ! the index of position (x,y) among peak ipeak's candidates
        integer function index_of( ipeak, x, y )
            integer, intent(in) :: ipeak, x, y
            integer :: icand
            index_of = 0
            do icand = first(ipeak),first(ipeak+1)-1
                if( cands(icand,1) == x .and. cands(icand,2) == y ) index_of = icand
            end do
        end function index_of

    end subroutine test_fine_neighbourhoods

    ! The cap keeps the nmax highest scores in their places, all of them for nmax 0 or no more scores than nmax, and of
    ! equal scores at the bound exactly as many as make nmax
    subroutine test_cap()
        type(pickref) :: picker
        logical       :: keep(7)
        write(*,'(A)') 'test_cap'
        call picker%cap([0.3, 0.9, 0.1, 0.7, 0.5, 0.8, 0.2], 3, keep)
        call assert_true(all(keep .eqv. [.false., .true., .false., .true., .false., .true., .false.]),&
            &'the cap keeps the highest scores')
        call picker%cap([0.3, 0.9, 0.1, 0.7, 0.5, 0.8, 0.2], 0, keep)
        call assert_true(all(keep), 'no cap keeps all')
        call picker%cap([0.3, 0.9, 0.1, 0.7, 0.5, 0.8, 0.2], 7, keep)
        call assert_true(all(keep), 'a cap of as many as the scores keeps all')
        call picker%cap([0.5, 0.9, 0.5, 0.1, 0.5, 0.2, 0.5], 3, keep)
        call assert_true(count(keep) == 3 .and. keep(2), 'of equal scores at the bound as many as make the cap')
    end subroutine test_cap

    ! Competing pickers' picks merged: at a shared position the best score and its picker, the first picker of equal
    ! scores; then the first picker's separation (a pick within it of a better one goes); the first picker holds the
    ! merged picks by row, then column, and the picker of the most kept picks is named, the first of equal counts
    subroutine test_multiref_merge()
        type(pickref) :: pickers(3)
        integer       :: pickind, i
        logical       :: l_ok
        write(*,'(A)') 'test_multiref_merge'
        do i = 1,3
            pickers(i)%exists          = .true.
            pickers(i)%nx_fine         = 60
            pickers(i)%ny_fine         = 70
            pickers(i)%dist_thres_fine = 10.
        enddo
        ! picker 1: (5,5) 0.4 and (40,30) 0.6; picker 2: (5,5) 0.8, (50,30) 0.5 (within 10 of (40,30)) and (20,60) 0.3;
        ! picker 3: (20,60) 0.3, a tie with picker 2's
        pickers(1)%picks = reshape([5, 40,  5, 30], [2,2])
        pickers(1)%pick_scores = [0.4, 0.6]
        pickers(2)%picks = reshape([5, 50, 20,  5, 30, 60], [3,2])
        pickers(2)%pick_scores = [0.8, 0.5, 0.3]
        pickers(3)%picks = reshape([20,  60], [1,2])
        pickers(3)%pick_scores = [0.3]
        call multiref_merge(3, pickers, pickind)
        l_ok = size(pickers(1)%pick_scores) == 3
        if( l_ok ) l_ok = all(pickers(1)%picks(:,1) == [5, 40, 20]) .and. all(pickers(1)%picks(:,2) == [5, 30, 60])
        if( l_ok ) l_ok = all(pickers(1)%pick_scores == [0.8, 0.6, 0.3])
        call assert_true(l_ok, 'the merged picks: the best score a position, the first picker''s separation')
        call assert_true(pickind == 2, 'the picker of the most kept picks is named')
    end subroutine test_multiref_merge

end submodule simple_pickref_tester
