!@descr: unit tests of simple_pick_mic, the micrograph for picking: the resampling against its definition
module simple_pick_mic_tester
use simple_defs,       only: HP_BACKGR_SUBTR
use simple_string,     only: string
use simple_fileio,     only: del_file
use simple_image,      only: image
use simple_math,       only: round2even
use simple_pick_mic,   only: pick_mic
use simple_test_utils, only: assert_true, set_fixed_seed
implicit none
private
public :: run_all_pick_mic_tests

integer, parameter :: NX = 200, NY = 150 ! the test micrograph (pixels)
real,    parameter :: SMPD = 1.3         ! its sampling (A)

contains

    subroutine run_all_pick_mic_tests()
        write(*,'(A)') '**** running all pick_mic tests ****'
        call test_resample_definition()
        call test_resample_low_pass()
        call test_resample_repeats()
        call test_file_and_memory()
        call test_load_geometry()
    end subroutine run_all_pick_mic_tests

    ! The micrograph at 4 and at 2 A, for either contrast, with and without the background, is bit for bit the
    ! definition: the whole micrograph's background subtracted and transformed, the contrast flipped and the
    ! spectrum scaled by the pixel count, then cropped and transformed back.
    subroutine test_resample_definition()
        real,             parameter :: SMPDS(2)     = [4., 2.]
        character(len=5), parameter :: CONTRASTS(2) = ['black', 'white']
        type(image)    :: img, expected, got
        type(pick_mic) :: mic
        logical        :: l_same, l_backgr
        integer        :: ic, ib, is
        write(*,'(A)') 'test_resample_definition'
        call noise_micrograph(NX, NY, 20261237, img)
        l_same = .true.
        do ic = 1, 2
            do ib = 1, 2
                l_backgr = ib == 2
                call mic%new(CONTRASTS(ic), backgr=l_backgr)
                call mic%load(img, string('noise.mrc'))
                do is = 1, 2
                    call definition(img, SMPDS(is), CONTRASTS(ic) == 'black', l_backgr, expected)
                    call mic%resample(SMPDS(is), got)
                    l_same = l_same .and. all(got%get_ldim() == expected%get_ldim())
                    if( l_same ) l_same = all(got%get_rmat() == expected%get_rmat())
                    l_same = l_same .and. got%get_smpd() == expected%get_smpd()
                enddo
            enddo
        enddo
        call assert_true(l_same, 'the resampled micrograph is its definition bit for bit')
        call mic%kill
        call img%kill
        call expected%kill
        call got%kill
    end subroutine test_resample_definition

    ! The micrograph handed out low-passed is the resampled micrograph filtered by a transform pair of its own, to the
    ! rounding of that pair, at 4 and at 2 A; asked for again without the filter it has every shell.
    subroutine test_resample_low_pass()
        real, parameter :: SMPDS(2) = [4., 2.], LP = 15., TOL = 1.e-5 ! of the largest pixel
        type(image)    :: img, whole, expected, got
        type(pick_mic) :: mic
        logical        :: l_close, l_same
        integer        :: is
        write(*,'(A)') 'test_resample_low_pass'
        call noise_micrograph(NX, NY, 20261237, img)
        call mic%new('black', backgr=.false.)
        call mic%load(img, string('noise.mrc'))
        l_close = .true.
        l_same  = .true.
        do is = 1, 2
            call mic%resample(SMPDS(is), whole)
            call expected%copy(whole)
            call expected%fft
            call expected%bp(0., LP)
            call expected%ifft
            call mic%resample(SMPDS(is), got, LP)
            l_close = l_close .and. maxval(abs(got%get_rmat() - expected%get_rmat())) <= TOL * maxval(abs(expected%get_rmat()))
            call mic%resample(SMPDS(is), got)
            l_same  = l_same .and. all(got%get_rmat() == whole%get_rmat())
        enddo
        call assert_true(l_close, 'the micrograph low-passed as it is resampled is the resampled micrograph low-passed')
        call assert_true(l_same,  'the micrograph resampled after a low-passed one has every shell')
        call mic%kill
        call img%kill
        call whole%kill
        call expected%kill
        call got%kill
    end subroutine test_resample_low_pass

    ! Resampling leaves the micrograph as made, and the image it was made of as given: the coarse grid asked for
    ! again after the fine one has the same bits.
    subroutine test_resample_repeats()
        type(image)    :: img, first, other, again
        type(pick_mic) :: mic
        real, allocatable :: given(:,:,:)
        logical :: l_same
        write(*,'(A)') 'test_resample_repeats'
        call noise_micrograph(NX, NY, 20261237, img)
        given = img%get_rmat()
        call mic%new('black', backgr=.true.)
        call mic%load(img, string('noise.mrc'))
        call mic%resample(4., first)
        call mic%resample(2., other)
        call mic%resample(4., again)
        l_same = all(first%get_rmat() == again%get_rmat())
        call assert_true(l_same, 'a sampling asked for again gives the same bits')
        call assert_true(all(img%get_rmat() == given), 'the image the micrograph was made of stays as given')
        call mic%kill
        call img%kill
        call first%kill
        call other%kill
        call again%kill
    end subroutine test_resample_repeats

    ! The micrograph read from its file and the same micrograph given in memory are one micrograph, and so for files read
    ! after it into the micrograph at hand: one of another size, then one of the first size
    subroutine test_file_and_memory()
        character(len=*), parameter :: TMP_MIC_FILE = 'tmp_pick_mic_tester.mrc'
        integer,          parameter :: SIZES(2,2)   = reshape([NX+40,NY+30, NX,NY], [2,2])
        type(image)    :: img, from_file, from_memory
        type(pick_mic) :: mic_file, mic_memory
        logical        :: l_same
        integer        :: i
        write(*,'(A)') 'test_file_and_memory'
        call noise_micrograph(NX, NY, 20261237, img)
        call img%write(string(TMP_MIC_FILE), 1, del_if_exists=.true.)
        call mic_file%new('black', backgr=.true.)
        call mic_file%load(string(TMP_MIC_FILE), SMPD)
        call mic_memory%new('black', backgr=.true.)
        call mic_memory%load(img, string(TMP_MIC_FILE))
        call mic_file%resample(4., from_file)
        call mic_memory%resample(4., from_memory)
        l_same = all(from_file%get_rmat() == from_memory%get_rmat())
        call assert_true(l_same, 'from its file and from memory the micrograph gives the same bits')
        call assert_true(all(mic_file%get_ldim() == [NX, NY, 1]), 'the micrograph keeps its size')
        call assert_true(mic_file%get_smpd() == SMPD, 'the micrograph keeps its sampling')
        call assert_true(mic_file%get_name() == string(TMP_MIC_FILE), 'the micrograph keeps its name')
        call assert_true(.not. mic_file%is_empty(), 'a noise micrograph is not empty')
        do i = 1,size(SIZES,2)
            call noise_micrograph(SIZES(1,i), SIZES(2,i), 20270143 + i, img)
            call img%write(string(TMP_MIC_FILE), 1, del_if_exists=.true.)
            call mic_file%load(string(TMP_MIC_FILE), SMPD)
            call mic_file%resample(4., from_file)
            call mic_memory%kill
            call mic_memory%new('black', backgr=.true.)
            call mic_memory%load(img, string(TMP_MIC_FILE))
            call mic_memory%resample(4., from_memory)
            if( l_same ) l_same = all(from_file%get_ldim() == from_memory%get_ldim())
            if( l_same ) l_same = all(from_file%get_rmat() == from_memory%get_rmat())
        enddo
        call assert_true(l_same, 'files read after it into the micrograph at hand give a fresh one''s bits')
        call mic_file%kill
        call mic_memory%kill
        call img%kill
        call from_file%kill
        call from_memory%kill
        call del_file(TMP_MIC_FILE)
    end subroutine test_file_and_memory

    ! One micrograph after another: a second of the same size and sampling, then one of another size, then the first
    ! again, each loaded into the micrograph at hand and resampled into the image at hand, give a fresh micrograph's bits
    subroutine test_load_geometry()
        integer, parameter :: SIZES(2,3) = reshape([NX,NY, NX+40,NY+30, NX,NY], [2,3])
        integer, parameter :: SEEDS(3)   = [20270141, 20270142, 20270140]
        type(image)    :: img, held, fresh
        type(pick_mic) :: mic, mic_fresh
        logical        :: l_same
        integer        :: i
        write(*,'(A)') 'test_load_geometry'
        call mic%new('black', backgr=.true.)
        call noise_micrograph(NX, NY, 20270140, img)
        call mic%load(img, string('first.mrc'))
        call mic%resample(4., held)
        l_same = .true.
        do i = 1,size(SEEDS)
            call noise_micrograph(SIZES(1,i), SIZES(2,i), SEEDS(i), img)
            call mic%load(img, string('next.mrc'))
            call mic%resample(4., held)
            call mic_fresh%new('black', backgr=.true.)
            call mic_fresh%load(img, string('next.mrc'))
            call mic_fresh%resample(4., fresh)
            if( l_same ) l_same = all(held%get_ldim() == fresh%get_ldim())
            if( l_same ) l_same = all(held%get_rmat() == fresh%get_rmat())
            if( l_same ) l_same = all(mic%get_ldim() == [SIZES(1,i), SIZES(2,i), 1])
            call mic_fresh%kill
            call fresh%kill
        enddo
        call assert_true(l_same, 'a micrograph loaded after others, of its size or another, gives a fresh one''s bits')
        call mic%kill
        call img%kill
        call held%kill
    end subroutine test_load_geometry

    subroutine noise_micrograph( nx, ny, seed, img )
        integer,     intent(in)    :: nx, ny, seed
        type(image), intent(inout) :: img
        call set_fixed_seed(seed)
        call img%new([nx, ny, 1], SMPD)
        call img%gauran(1., 0.5)
    end subroutine noise_micrograph

    ! the definition of the micrograph at a sampling, step by step on a copy of img
    subroutine definition( img, smpd_out, l_black, l_backgr, out )
        type(image), intent(in)    :: img
        real,        intent(in)    :: smpd_out
        logical,     intent(in)    :: l_black, l_backgr
        type(image), intent(inout) :: out
        type(image) :: work
        integer     :: ldim(3)
        call work%new([NX, NY, 1], SMPD)
        call work%copy_fast(img)
        if( l_backgr ) call work%subtract_background(HP_BACKGR_SUBTR)
        call work%fft
        if( l_black ) call work%mul(-1.)
        call work%mul(real(NX * NY))
        ldim = [round2even(real(NX) * (SMPD / smpd_out)), round2even(real(NY) * (SMPD / smpd_out)), 1]
        call out%new(ldim, smpd_out)
        call out%set_ft(.true.)
        call work%clip(out)
        call out%ifft
        call work%kill
    end subroutine definition

end module simple_pick_mic_tester
