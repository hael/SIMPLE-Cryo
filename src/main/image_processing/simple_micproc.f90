!@descr: operations on micrographs
module simple_micproc
use simple_core_module_api
use simple_image,     only: image
use simple_image_bin, only: image_bin
implicit none
#include "simple_local_flags.inc"

contains

    function sample_filetab( filetab, nsample ) result(filetab_smpl)
        class(string), intent(in) :: filetab(:)
        integer,       intent(in) :: nsample
        type(string), allocatable :: filetab_smpl(:)
        integer,      allocatable :: inds(:)
        type(ran_tabu) :: rt
        integer        :: n
        n   = size(filetab)
        rt = ran_tabu(n)
        allocate(inds(nsample), source=0)
        call rt%ne_ran_iarr(inds)
        call rt%kill
        allocate(filetab_smpl(nsample))
        filetab_smpl = filetab(inds)
    end function sample_filetab

    subroutine read_mic( micname, mic_out )
        class(string), intent(in)    :: micname ! micrograph file name
        type(image),   intent(inout) :: mic_out
        integer :: nframes, ldim(3)
        real    :: smpd
        call find_ldim_nptcls(micname, ldim, nframes)
        smpd = find_img_smpd(micname)
        if( ldim(3) /= 1 .or. nframes /= 1 ) THROW_HARD('Only for 2D images')
        call mic_out%new(ldim, smpd)
        call mic_out%read(micname)
    end subroutine read_mic

    ! mic_bin: made for mic_den's size and sampling; rt_steps: wall seconds of the threshold, the erosion and the
    ! background component
    subroutine binarize_mic_den( mic_den, frac_fg, mic_bin, rt_steps )
        use simple_timer, only: clock_count, tdiff
        class(image),     intent(in)    :: mic_den
        real,             intent(in)    :: frac_fg
        class(image_bin), intent(inout) :: mic_bin
        real(dp),         intent(out)   :: rt_steps(3)
        integer(timer_int_kind) :: tp(0:3) ! clock at the start and after each step
        real                    :: bin_t
        integer                 :: i
        if( any(mic_bin%get_ldim() /= mic_den%get_ldim()) ) THROW_HARD('a binary image of another size; binarize_mic_den')
        tp(0) = clock_count()
        call mic_bin%copy_fast(mic_den)
        call mic_bin%calc_bin_thres(frac_fg, bin_t)
        call mic_bin%binarize(bin_t)
        call mic_bin%set_imat
        tp(1) = clock_count()
        call mic_bin%erode(2) ! two pixels, -8 A
        tp(2) = clock_count()
        call mic_bin%set_largestcc2background
        call mic_bin%inv_bimg()
        tp(3) = clock_count()
        rt_steps = [(tdiff(tp(i), tp(i-1)), i = 1,3)]
    end subroutine binarize_mic_den

end module simple_micproc
