!@descr: unit tests of simple_pickref_corr_batch: the batched Pearson correlation of reference picking and a single-precision form of it held to the score's definition, its refused windows and references, and a team of three against one thread
module simple_pickref_corr_batch_tester
use simple_test_utils,         only: assert_true, set_fixed_seed
use simple_defs,               only: dp
use simple_image,              only: image
use simple_rnd,                only: gasdev, ran3
use simple_pickref_corr_batch, only: pickref_corr_batch
use simple_pickref_bank,       only: pickref_bank
use simple_test_pick_fixture,  only: pickref_score_definition, pickref_score_tiles
implicit none
private
public :: run_all_pickref_corr_batch_tests

integer,  parameter :: T_NX      = 96, T_NY = 80, T_BOX = 12, T_NREFS = 3, T_NFIX = 8, T_NPOS = 40, T_BATCH = 7
integer,  parameter :: T_YDRAW   = 44    ! the drawn windows' last corner row: they stay clear of the flat block
real,     parameter :: T_NOISE   = 0.1   ! the micrograph's noise relative to the planted unit-variance references
real(dp), parameter :: TOL_SCORE = 1.d-4 ! single-precision products of T_BOX**2 terms against the double sums
real,     parameter :: PLANT_MIN = 0.98  ! a planted reference under T_NOISE correlates at 1/sqrt(1 + 0.01)
integer,  parameter :: MIC_SIZE  = 2560  ! a micrograph's side (pixels)
! the largest deviation from the definition each case allows the production scores (PROD) and the single-precision
! form (TILES): three times the largest deviation of a correct correlation on the case
real(dp), parameter :: TOL_SIZE_PROD = 2.33e-6_dp, TOL_SIZE_TILES = 3.48e-7_dp
real(dp), parameter :: TOL_WEAK_PROD = 7.84e-6_dp, TOL_WEAK_TILES = 5.34e-7_dp
real(dp), parameter :: TOL_BACK_PROD = 2.75e-7_dp, TOL_BACK_TILES = 1.16e-6_dp
real(dp), parameter :: TOL_EDGE_PROD = 1.84e-6_dp, TOL_EDGE_TILES = 4.36e-7_dp
real(dp), parameter :: TOL_TIE_PROD  = 8.35e-7_dp, TOL_TIE_TILES  = 5.77e-7_dp
real(dp), parameter :: TOL_HALF_PROD = 1.66e-4_dp, TOL_HALF_TILES = 9.71e-9_dp

contains

    subroutine run_all_pickref_corr_batch_tests()
        write(*,'(A)') '**** running all pickref corr batch tests ****'
        call test_scores()
        call test_team_identity()
        call test_score_micrograph_size()
        call test_score_weak_variance()
        call test_score_strong_background()
        call test_score_corners()
        call test_score_near_tie()
        call test_score_flat_halves()
    end subroutine run_all_pickref_corr_batch_tests

    ! A noise micrograph (values rmic) with reference 1 planted at (8,8) and (60,8), reference 2 (flat) at (34,40), a flat
    ! block from (72,56); the references (values rrefs) 1 and 3 zero-mean unit-variance; positions 1-8 fixed (the plants,
    ! an unrelated window, the flat block, three outside the micrograph), the rest drawn above the flat block
    subroutine make_fixture( mic, refs, valid, pos, rmic, rrefs )
        type(image), intent(inout) :: mic, refs(T_NREFS)
        logical,     intent(out)   :: valid(T_NREFS)
        integer,     intent(out)   :: pos(T_NPOS,2)
        real,        intent(out)   :: rmic(T_NX,T_NY), rrefs(T_BOX,T_BOX,T_NREFS)
        real    :: rmat(T_NX,T_NY,1), rref(T_BOX,T_BOX,1,T_NREFS)
        integer :: iref, i, j, ip
        call set_fixed_seed(20261123)
        do iref = 1,T_NREFS
            do j = 1,T_BOX
                do i = 1,T_BOX
                    rref(i,j,1,iref) = gasdev()
                enddo
            enddo
            rref(:,:,1,iref) = rref(:,:,1,iref) - sum(rref(:,:,1,iref)) / real(T_BOX**2)
            rref(:,:,1,iref) = rref(:,:,1,iref) / sqrt(sum(rref(:,:,1,iref)**2) / real(T_BOX**2))
        enddo
        rref(:,:,1,2) = 0.7
        do iref = 1,T_NREFS
            call refs(iref)%new([T_BOX,T_BOX,1], 1.)
            call refs(iref)%set_rmat(rref(:,:,:,iref), .false.)
        enddo
        valid = [.true., .false., .true.]
        do j = 1,T_NY
            do i = 1,T_NX
                rmat(i,j,1) = T_NOISE * gasdev()
            enddo
        enddo
        rmat( 9:20,  9:20,1) = rmat( 9:20,  9:20,1) + rref(:,:,1,1)
        rmat(61:72,  9:20,1) = rmat(61:72,  9:20,1) + rref(:,:,1,1)
        rmat(35:46, 41:52,1) = rmat(35:46, 41:52,1) + rref(:,:,1,2)
        rmat(73:T_NX, 57:T_NY,1) = 0.5
        call mic%new([T_NX,T_NY,1], 1.)
        call mic%set_rmat(rmat, .false.)
        rmic  = rmat(:,:,1)
        rrefs = rref(:,:,1,:)
        pos(1:T_NFIX,1) = [ 8, 60, 34, 30, 76, -1, 90,  5]
        pos(1:T_NFIX,2) = [ 8,  8, 40, 10, 60,  5,  5, 75]
        do ip = T_NFIX+1,T_NPOS
            pos(ip,1) = min(T_NX - T_BOX, int(ran3() * real(T_NX - T_BOX + 1)))
            pos(ip,2) = min(T_YDRAW, int(ran3() * real(T_YDRAW + 1)))
        enddo
    end subroutine make_fixture

    ! every window inside the micrograph scores the definition's correlation over the accepted references; a planted
    ! accepted reference correlates, an unrelated window does not, and a flat window or one reaching outside the
    ! micrograph scores -1; the flat reference is refused: a bank of it alone scores no window
    subroutine test_scores()
        type(pickref_corr_batch) :: corr
        type(pickref_bank)       :: bank, bank_flat
        type(image)              :: mic, refs(T_NREFS)
        logical                  :: valid(T_NREFS)
        integer                  :: pos(T_NPOS,2), ip, iref
        real                     :: scores(T_NPOS), rmic(T_NX,T_NY), rrefs(T_BOX,T_BOX,T_NREFS)
        real(dp)                 :: err
        write(*,'(A)') 'test_scores'
        call make_fixture(mic, refs, valid, pos, rmic, rrefs)
        call bank%new(refs, 1., 1.)
        call assert_true(all(bank%get_valid() .eqv. valid), 'the bank refuses the flat reference and accepts the others')
        call corr%new(T_BOX, T_NREFS, T_BATCH)
        call corr%score_positions(mic, bank, pos, scores)
        err = 0._dp
        do ip = 1,T_NPOS
            if( ip >= 5 .and. ip <= T_NFIX ) cycle
            err = max(err, abs(real(scores(ip),dp) - pickref_score_definition(rmic, rrefs, pos(ip,:))))
        enddo
        call assert_true(err < TOL_SCORE, 'a window scores the best Pearson correlation over the accepted references')
        call assert_true(scores(1) > PLANT_MIN .and. scores(2) > PLANT_MIN, 'a planted accepted reference correlates')
        call assert_true(scores(4) < 0.5, 'an unrelated window does not correlate')
        call assert_true(scores(5) == -1., 'a flat window scores -1')
        call assert_true(all(scores(6:8) == -1.), 'a window reaching outside the micrograph scores -1')
        call bank_flat%new(refs(2:2), 1., 1.)
        call corr%new(T_BOX, 1, T_BATCH)
        call corr%score_positions(mic, bank_flat, pos, scores)
        call assert_true(all(scores == -1.), 'a bank of a flat reference alone scores no window')
        call corr%kill
        call bank%kill
        call bank_flat%kill
        call mic%kill
        do iref = 1,T_NREFS
            call refs(iref)%kill
        enddo
    end subroutine test_scores

    ! a bank made on a team of three is the bank of one thread (its refusals and its products with windows),
    ! and batches of T_BATCH positions on a team of three give the scores of one thread, bit for bit
    subroutine test_team_identity()
        !$ use omp_lib, only: omp_get_max_threads, omp_set_num_threads
        integer, parameter :: NWIN = 5
        type(pickref_corr_batch) :: corr
        type(pickref_bank)       :: bank, bank_team
        type(image)              :: mic, refs(T_NREFS)
        logical                  :: valid(T_NREFS)
        integer                  :: pos(T_NPOS,2), nthr_prev, iref, i, j
        real                     :: scores1(T_NPOS), scoresn(T_NPOS), windows(T_BOX*T_BOX,NWIN), dots(T_NREFS,NWIN)
        real                     :: dots_team(T_NREFS,NWIN), rmic(T_NX,T_NY), rrefs(T_BOX,T_BOX,T_NREFS)
        write(*,'(A)') 'test_team_identity'
        call make_fixture(mic, refs, valid, pos, rmic, rrefs)
        nthr_prev = 1
        !$ nthr_prev = omp_get_max_threads()
        !$ call omp_set_num_threads(1)
        call bank%new(refs, 1., 1.)
        !$ call omp_set_num_threads(3)
        call bank_team%new(refs, 1., 1.)
        do j = 1,NWIN
            do i = 1,T_BOX*T_BOX
                windows(i,j) = real(gasdev())
            enddo
        enddo
        call bank%products(windows, dots)
        call bank_team%products(windows, dots_team)
        call assert_true(all(bank_team%get_valid() .eqv. bank%get_valid()) .and. all(transfer(dots_team, [0]) == transfer(dots, [0])),&
            &'a bank made on a team of three is the bank of one thread, bit for bit')
        !$ call omp_set_num_threads(1)
        call corr%new(T_BOX, T_NREFS, T_BATCH) ! its arrays grow for the team of three
        call corr%score_positions(mic, bank, pos, scores1)
        !$ call omp_set_num_threads(3)
        call corr%score_positions(mic, bank, pos, scoresn)
        !$ call omp_set_num_threads(nthr_prev)
        call assert_true(all(transfer(scoresn, [0]) == transfer(scores1, [0])), &
            &'batches on a team of three give the scores of one thread, bit for bit')
        call corr%kill
        call bank%kill
        call bank_team%kill
        call mic%kill
        do iref = 1,T_NREFS
            call refs(iref)%kill
        enddo
    end subroutine test_team_identity

    ! Gaussian noise on a micrograph's MIC_SIZE**2 pixels with copies of three references of 64 pixels planted at drawn
    ! corners: the planted windows, windows drawn over the whole micrograph and its four corner windows
    subroutine test_score_micrograph_size()
        integer,  parameter   :: BOX = 64, NREFS = 3, NPLANT = 20, NDRAW = 100
        real,     allocatable :: rmat(:,:,:), rrefs(:,:,:)
        real(dp), allocatable :: def(:)
        integer,  allocatable :: pos(:,:)
        integer :: ip
        write(*,'(A)') 'test_score_micrograph_size'
        call set_fixed_seed(20270101)
        call draw_noise(BOX, BOX, NREFS, 1., rrefs)
        call draw_noise(MIC_SIZE, MIC_SIZE, 1, 1., rmat)
        allocate(pos(NPLANT+NDRAW+4,2))
        do ip = 1,NPLANT+NDRAW
            pos(ip,:) = draw_corner([0, 0], [MIC_SIZE-BOX, MIC_SIZE-BOX])
            if( ip <= NPLANT ) call plant(rmat, rrefs(:,:,1+mod(ip,NREFS)), 1., pos(ip,:))
        enddo
        pos(NPLANT+NDRAW+1:,1) = [0, MIC_SIZE-BOX, 0, MIC_SIZE-BOX]
        pos(NPLANT+NDRAW+1:,2) = [0, 0, MIC_SIZE-BOX, MIC_SIZE-BOX]
        call check_case('micrograph size', rmat, rrefs, pos, TOL_SIZE_PROD, TOL_SIZE_TILES, def)
        call assert_true(all(def > -1._dp), 'the micrograph size case: every window inside the micrograph is scored')
    end subroutine test_score_micrograph_size

    ! windows of weak variance beside strong ones: noise of standard deviation 1 on the left half, WEAK on the right
    ! with copies of the references scaled by WEAK planted there; a right window varies by about WEAK**2, far above
    ! TINY and far below what single-precision sums over the whole micrograph resolve
    subroutine test_score_weak_variance()
        integer,  parameter   :: NX = 192, NY = 160, BOX = 16, NREFS = 2, NPLANT = 4, NDRAW = 60, NACROSS = 4
        real,     parameter   :: WEAK = 1.e-4
        real,     allocatable :: rmat(:,:,:), rrefs(:,:,:), weak_half(:,:,:)
        real(dp), allocatable :: def(:)
        integer,  allocatable :: pos(:,:)
        integer :: ip
        write(*,'(A)') 'test_score_weak_variance'
        call set_fixed_seed(20270102)
        call draw_noise(BOX, BOX, NREFS, 1., rrefs)
        call draw_noise(NX, NY, 1, 1., rmat)
        call draw_noise(NX/2, NY, 1, WEAK, weak_half)
        rmat(NX/2+1:,:,:) = weak_half
        allocate(pos(NPLANT+NDRAW+NACROSS,2))
        do ip = 1,NPLANT+NDRAW
            pos(ip,:) = draw_corner([NX/2, 0], [NX-BOX, NY-BOX])
            if( ip <= NPLANT ) call plant(rmat, rrefs(:,:,1+mod(ip,NREFS)), WEAK, pos(ip,:))
        enddo
        do ip = 1,NACROSS
            pos(NPLANT+NDRAW+ip,:) = [NX/2 - BOX/2, (ip-1) * (NY-BOX) / (NACROSS-1)]
        enddo
        call check_case('weak variance', rmat, rrefs, pos, TOL_WEAK_PROD, TOL_WEAK_TILES, def)
        call assert_true(all(def > -1._dp), 'the weak variance case: every window of weak variance is scored')
    end subroutine test_score_weak_variance

    ! a strong background: noise of standard deviation 1 and planted copies on a constant of BACKGR
    subroutine test_score_strong_background()
        integer,  parameter   :: NX = 96, NY = 80, BOX = 12, NREFS = 3, NPLANT = 4, NDRAW = 40
        real,     parameter   :: BACKGR = 1.e4
        real,     allocatable :: rmat(:,:,:), rrefs(:,:,:)
        real(dp), allocatable :: def(:)
        integer,  allocatable :: pos(:,:)
        integer :: ip
        write(*,'(A)') 'test_score_strong_background'
        call set_fixed_seed(20270103)
        call draw_noise(BOX, BOX, NREFS, 1., rrefs)
        call draw_noise(NX, NY, 1, 1., rmat)
        allocate(pos(NPLANT+NDRAW,2))
        do ip = 1,NPLANT+NDRAW
            pos(ip,:) = draw_corner([0, 0], [NX-BOX, NY-BOX])
            if( ip <= NPLANT ) call plant(rmat, rrefs(:,:,1+mod(ip,NREFS)), 1., pos(ip,:))
        enddo
        rmat = rmat + BACKGR
        call check_case('strong background', rmat, rrefs, pos, TOL_BACK_PROD, TOL_BACK_TILES, def)
        call assert_true(all(def(:NPLANT) > 0.5_dp), 'the strong background case: a planted copy correlates')
    end subroutine test_score_strong_background

    ! the corners: copies planted in the micrograph's four corner windows, which are scored; the windows one pixel
    ! further out score -1; windows touching one edge are scored
    subroutine test_score_corners()
        integer,  parameter   :: NX = 96, NY = 80, BOX = 12, NREFS = 2
        integer,  parameter   :: CORNERS(4,2) = reshape([0, NX-BOX, 0, NX-BOX, 0, 0, NY-BOX, NY-BOX], [4,2])
        integer,  parameter   :: OUTSIDE(4,2) = reshape([-1, NX-BOX+1, 0, NX-BOX, 0, 0, NY-BOX+1, -1], [4,2])
        integer,  parameter   :: EDGES(4,2)   = reshape([0, NX-BOX, 30, 50, 30, 40, 0, NY-BOX], [4,2])
        real,     allocatable :: rmat(:,:,:), rrefs(:,:,:)
        real(dp), allocatable :: def(:)
        integer :: ip, pos(12,2)
        write(*,'(A)') 'test_score_corners'
        call set_fixed_seed(20270104)
        call draw_noise(BOX, BOX, NREFS, 1., rrefs)
        call draw_noise(NX, NY, 1, 0.1, rmat)
        do ip = 1,4
            call plant(rmat, rrefs(:,:,1+mod(ip,NREFS)), 1., CORNERS(ip,:))
        enddo
        pos(1:4,:)  = CORNERS
        pos(5:8,:)  = OUTSIDE
        pos(9:12,:) = EDGES
        call check_case('corners', rmat, rrefs, pos, TOL_EDGE_PROD, TOL_EDGE_TILES, def)
        call assert_true(all(def(1:4) > 0.5_dp) .and. all(def(9:12) > -1._dp) .and. all(def(5:8) == -1._dp),&
            &'the corners case: the corner and edge windows are scored, those reaching outside are not')
    end subroutine test_score_corners

    ! two references whose scores nearly tie: the second is the first with noise of a twentieth of its deviation added
    ! (correlation about 0.9988), each planted three times under weak noise; the best of the two is taken
    subroutine test_score_near_tie()
        integer,  parameter   :: NX = 96, NY = 80, BOX = 12, NPLANT = 6, NDRAW = 20
        real,     allocatable :: rmat(:,:,:), rrefs(:,:,:), perturb(:,:,:)
        real(dp), allocatable :: def(:)
        integer,  allocatable :: pos(:,:)
        integer :: ip
        write(*,'(A)') 'test_score_near_tie'
        call set_fixed_seed(20270105)
        call draw_noise(BOX, BOX, 3, 1., rrefs)
        call draw_noise(BOX, BOX, 1, 0.05, perturb)
        rrefs(:,:,2) = rrefs(:,:,1) + perturb(:,:,1)
        call draw_noise(NX, NY, 1, 0.1, rmat)
        allocate(pos(NPLANT+NDRAW,2))
        pos(1:NPLANT,1) = [ 4, 30, 60,  4, 30, 60]
        pos(1:NPLANT,2) = [ 4,  4,  4, 40, 40, 40]
        do ip = 1,NPLANT
            call plant(rmat, rrefs(:,:,1+(ip-1)/3), 1., pos(ip,:))
        enddo
        do ip = NPLANT+1,NPLANT+NDRAW
            pos(ip,:) = draw_corner([0, 0], [NX-BOX, NY-BOX])
        enddo
        call check_case('near tie', rmat, rrefs, pos, TOL_TIE_PROD, TOL_TIE_TILES, def)
        call assert_true(all(def(:NPLANT) > 0.9_dp), 'the near tie case: a planted copy correlates')
    end subroutine test_score_near_tie

    ! MIC_SIZE**2 pixels of -1 on the left half and +1 on the right, the outermost pixels of the first row at -0.99 and
    ! +0.99: the two corner windows of 128 pixels on that row vary by 6.1e-9, which single-precision sums over the
    ! micrograph cannot resolve; windows inside a half score -1, windows across the halves are scored
    subroutine test_score_flat_halves()
        integer,  parameter   :: BOX = 128, NREFS = 2
        integer,  parameter   :: POS(6,2) = reshape([0, MIC_SIZE-BOX, 100, 2000, MIC_SIZE/2-BOX/2, MIC_SIZE/2-100,&
                                                    &0, 0, 500, 500, 300, 1000], [6,2])
        real,     allocatable :: rmat(:,:,:), rrefs(:,:,:)
        real(dp), allocatable :: def(:)
        write(*,'(A)') 'test_score_flat_halves'
        call set_fixed_seed(20270106)
        call draw_noise(BOX, BOX, NREFS, 1., rrefs)
        allocate(rmat(MIC_SIZE,MIC_SIZE,1))
        rmat(:MIC_SIZE/2,:,1)   = -1.
        rmat(MIC_SIZE/2+1:,:,1) =  1.
        rmat(1,1,1)             = -0.99
        rmat(MIC_SIZE,1,1)      =  0.99
        call check_case('flat halves', rmat, rrefs, POS, TOL_HALF_PROD, TOL_HALF_TILES, def)
        call assert_true(all(def(1:2) > -1._dp) .and. all(def(3:4) == -1._dp) .and. all(def(5:6) > -1._dp),&
            &'the flat halves case: the corner windows and those across the halves are scored, flat ones are not')
    end subroutine test_score_flat_halves

    ! the positions (corners, base 0) of rmat scored by the correlation on a bank of rrefs and by the single-precision
    ! form, both held to the definition def: the same windows refused, the scores within tol_prod and tol_tiles
    subroutine check_case( label, rmat, rrefs, pos, tol_prod, tol_tiles, def )
        character(len=*),      intent(in)  :: label
        real,                  intent(in)  :: rmat(:,:,:), rrefs(:,:,:)
        integer,               intent(in)  :: pos(:,:) ! (positions, 2)
        real(dp),              intent(in)  :: tol_prod, tol_tiles
        real(dp), allocatable, intent(out) :: def(:)
        type(pickref_corr_batch) :: corr
        type(pickref_bank)       :: bank
        type(image)              :: mic
        type(image), allocatable :: refs(:)
        real,        allocatable :: prod(:), tiles(:)
        logical,     allocatable :: scored(:)
        integer :: ip, iref, box
        box = size(rrefs,1)
        allocate(refs(size(rrefs,3)), prod(size(pos,1)), tiles(size(pos,1)), def(size(pos,1)))
        do iref = 1,size(rrefs,3)
            call refs(iref)%new([box,box,1], 1.)
            call refs(iref)%set_rmat(rrefs(:,:,iref:iref), .false.)
        enddo
        call mic%new([size(rmat,1),size(rmat,2),1], 1.)
        call mic%set_rmat(rmat, .false.)
        call bank%new(refs, 1., 1.)
        call corr%new(box, size(refs))
        call corr%score_positions(mic, bank, pos, prod)
        do ip = 1,size(pos,1)
            def(ip)   = pickref_score_definition(rmat(:,:,1), rrefs, pos(ip,:))
            tiles(ip) = pickref_score_tiles(rmat(:,:,1), rrefs, pos(ip,:))
        enddo
        scored = def > -1._dp
        call assert_true(all(scored .eqv. (prod > -1.)),&
            &'the '//label//' case: the correlation refuses the windows the definition refuses')
        call assert_true(all(scored .eqv. (tiles > -1.)),&
            &'the '//label//' case: the single-precision form refuses the windows the definition refuses')
        call assert_true(maxval(abs(real(prod,dp) - def), mask=scored) <= tol_prod,&
            &'the '//label//' case: the correlation scores the definition''s correlation')
        call assert_true(maxval(abs(real(tiles,dp) - def), mask=scored) <= tol_tiles,&
            &'the '//label//' case: the single-precision form scores the definition''s correlation')
        call corr%kill
        call bank%kill
        call mic%kill
        do iref = 1,size(refs)
            call refs(iref)%kill
        enddo
    end subroutine check_case

    ! n3 arrays of nx x ny values of Gaussian noise of standard deviation sdev
    subroutine draw_noise( nx, ny, n3, sdev, x )
        integer,           intent(in)  :: nx, ny, n3
        real,              intent(in)  :: sdev
        real, allocatable, intent(out) :: x(:,:,:)
        integer :: i, j, k
        allocate(x(nx,ny,n3))
        do k = 1,n3
            do j = 1,ny
                do i = 1,nx
                    x(i,j,k) = sdev * gasdev()
                enddo
            enddo
        enddo
    end subroutine draw_noise

    ! a corner drawn uniformly from lo to hi, both included
    function draw_corner( lo, hi ) result( corner )
        integer, intent(in) :: lo(2), hi(2)
        integer :: corner(2), i
        do i = 1,2
            corner(i) = min(hi(i), lo(i) + int(ran3() * real(hi(i) - lo(i) + 1)))
        enddo
    end function draw_corner

    ! ref times amp added to the window of rmat at corner (base 0)
    subroutine plant( rmat, ref, amp, corner )
        real,    intent(inout) :: rmat(:,:,:)
        real,    intent(in)    :: ref(:,:), amp
        integer, intent(in)    :: corner(2)
        rmat(corner(1)+1:corner(1)+size(ref,1),corner(2)+1:corner(2)+size(ref,2),1) = &
            &rmat(corner(1)+1:corner(1)+size(ref,1),corner(2)+1:corner(2)+size(ref,2),1) + amp * ref
    end subroutine plant

end module simple_pickref_corr_batch_tester
