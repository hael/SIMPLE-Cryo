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
        call test_resample_repeats()
        call test_file_and_memory()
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
        call noise_micrograph(img)
        l_same = .true.
        do ic = 1, 2
            do ib = 1, 2
                l_backgr = ib == 2
                call mic%new(img, string('noise.mrc'), CONTRASTS(ic), backgr=l_backgr)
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

    ! Resampling leaves the micrograph as made, and the image it was made of as given: the coarse grid asked for
    ! again after the fine one has the same bits.
    subroutine test_resample_repeats()
        type(image)    :: img, first, other, again
        type(pick_mic) :: mic
        real, allocatable :: given(:,:,:)
        logical :: l_same
        write(*,'(A)') 'test_resample_repeats'
        call noise_micrograph(img)
        given = img%get_rmat()
        call mic%new(img, string('noise.mrc'), 'black', backgr=.true.)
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

    ! The micrograph read from its file and the same micrograph given in memory are one micrograph
    subroutine test_file_and_memory()
        character(len=*), parameter :: TMP_MIC_FILE = 'tmp_pick_mic_tester.mrc'
        type(image)    :: img, from_file, from_memory
        type(pick_mic) :: mic_file, mic_memory
        logical        :: l_same
        write(*,'(A)') 'test_file_and_memory'
        call noise_micrograph(img)
        call img%write(string(TMP_MIC_FILE), 1, del_if_exists=.true.)
        call mic_file%new(string(TMP_MIC_FILE), SMPD, 'black', backgr=.true.)
        call mic_memory%new(img, string(TMP_MIC_FILE), 'black', backgr=.true.)
        call mic_file%resample(4., from_file)
        call mic_memory%resample(4., from_memory)
        l_same = all(from_file%get_rmat() == from_memory%get_rmat())
        call assert_true(l_same, 'from its file and from memory the micrograph gives the same bits')
        call assert_true(all(mic_file%get_ldim() == [NX, NY, 1]), 'the micrograph keeps its size')
        call assert_true(mic_file%get_smpd() == SMPD, 'the micrograph keeps its sampling')
        call assert_true(mic_file%get_name() == string(TMP_MIC_FILE), 'the micrograph keeps its name')
        call assert_true(.not. mic_file%is_empty(), 'a noise micrograph is not empty')
        call mic_file%kill
        call mic_memory%kill
        call img%kill
        call from_file%kill
        call from_memory%kill
        call del_file(TMP_MIC_FILE)
    end subroutine test_file_and_memory

    subroutine noise_micrograph( img )
        type(image), intent(inout) :: img
        call set_fixed_seed(20261237)
        call img%new([NX, NY, 1], SMPD)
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
