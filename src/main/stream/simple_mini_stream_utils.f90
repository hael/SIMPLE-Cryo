!@descr: utilities for running the mini batch version of the stream
module simple_mini_stream_utils
use simple_core_module_api
use simple_micproc
use simple_sp_project,         only: sp_project
use simple_picksegdiam,        only: picksegdiam
use simple_pick_mic,           only: pick_mic
use simple_parameters,         only: parameters
use simple_image_bin,          only: image_bin
use simple_image,              only: image
use simple_cmdline,            only: cmdline
use simple_gui_utils,          only: mic2thumb
use simple_nrtxtfile,          only: nrtxtfile
use simple_segdiam_bin_picker, only: MOLDIAMS_PICK
implicit none
#include "simple_local_flags.inc"

contains

    ! part and numlen name the file of the SEGPICK records
    subroutine segdiampick_preprocess( spproj, pcontrast, outdir, part, numlen )
        class(sp_project), intent(inout) :: spproj
        character(len=*),  intent(in)    :: pcontrast
        class(string),     intent(in)    :: outdir
        integer,           intent(in)    :: part, numlen
        type(pick_mic)    :: mic
        type(picksegdiam) :: picker
        type(string)      :: mic_name, mic_den_name, mic_bin_name, mic_diam_name
        integer           :: imic, nptcls
        real              :: smpd
        logical           :: l_empty
        ! parse project
        smpd = spproj%get_smpd()
        if( .not. spproj%os_mic%isthere(1, 'intg')) return
        ! diameter estimation
        do imic = 1, spproj%os_mic%get_noris()
            if( .not. spproj%os_mic%isthere(imic, 'intg')) cycle
            if( spproj%os_mic%get(imic, 'state') < 1.0 )   cycle
            ! Segmentation & picking
            call spproj%os_mic%getter(imic, 'intg', mic_name)
            mic_den_name  = filepath(outdir, append2basename(mic_name, DEN_SUFFIX))
            mic_bin_name  = filepath(outdir, append2basename(mic_name, BIN_SUFFIX))
            mic_diam_name = swap_suffix(mic_name, TXT_EXT, '.mrc')
            mic_diam_name = filepath(outdir, append2basename(mic_diam_name, DIAMS_SUFFIX))
            call mic%new(mic_name, smpd, pcontrast, backgr=.true.)
            call picker%pick(mic, maxval(MOLDIAMS_PICK), denfname=mic_den_name, binfname=mic_bin_name, empty=l_empty)
            if( L_BENCH_GLOB ) call picker%write_bench(mic, part, numlen)
            call mic%kill
            if(l_empty) then
                ! empty micrograph -> state=0
                call spproj%os_mic%set(imic, 'state', 0)
                cycle
            endif
            call spproj%os_mic%set(imic, 'mic_den',  mic_den_name)
            call spproj%os_mic%set(imic, 'mic_bin',  mic_bin_name)   
            if( picker%get_nboxes() == 0 ) cycle
            call picker%write_pos_and_diams(mic_diam_name, nptcls)
            call spproj%os_mic%set(imic, 'mic_diam', mic_diam_name)
        end do
        call picker%kill
        call mic_name%kill
        call mic_den_name%kill
        call mic_bin_name%kill
        call mic_diam_name%kill
    end subroutine segdiampick_preprocess

    subroutine segdiampick_mics( spproj, pcontrast, mic_to, moldiam_max, box_in_pix, mskdiam )
        class(sp_project), intent(inout) :: spproj
        character(len=*),  intent(in)    :: pcontrast
        integer,           intent(inout) :: mic_to  ! last micrograph to process
        real,              intent(in)    :: moldiam_max
        integer,           intent(out)   :: box_in_pix
        real,              intent(out)   :: mskdiam ! estimated mask diameter
        logical,      parameter   :: DEBUG = .true.
        real,         parameter   :: SMPD_SHRINK1  = 4.0,  SIGMA_CRIT = 2., SIGMA_CRIT_MSK = 2.5
        integer,      parameter   :: BOXFAC        = 3, NQ_DIAMS = 10
        type(string), allocatable :: micnames(:), mic_den_names(:), mic_bin_names(:), thumb_names(:)
        integer,      allocatable :: diam_labels(:), orimap(:)
        real,         allocatable :: diams_arr(:), diams_arr_ts(:), tmp(:)
        real,         allocatable :: diam_means(:), abs_z_scores(:)
        type(string)       :: boxfile, fbody_here, ext, str_intg
        type(pick_mic)     :: mic
        type(picksegdiam)  :: picker
        type(image)        :: mic_den
        type(image_bin)    :: mic_bin
        type(stats_struct) :: diam_stats
        type(nrtxtfile)    :: diams_file
        integer            :: nmics, ldim_raw(3), ldim_bin(3), nframes, imic, pop, nptcls, i
        real               :: mad, smpd
        ! parse project
        smpd = spproj%get_smpd()
        call spproj%get_mics_table(micnames, orimap)
        nmics = size(micnames)
        if( mic_to > nmics )then
            THROW_WARN('mic_to out of range, setting current mic_to='//int2str(mic_to)//', to nmics='//int2str(nmics))
            mic_to = nmics
        endif
        ! the micrographs' size, the first one's
        call find_ldim_nptcls(micnames(1), ldim_raw, nframes)
        allocate(mic_den_names(mic_to), mic_bin_names(mic_to), thumb_names(mic_to))
        ! diameter estimation
        do imic = 1, mic_to
            fbody_here        = basename(micnames(imic))
            ext               = fname2ext(fbody_here)
            fbody_here        = get_fbody(fbody_here, ext)
            thumb_names(imic) = fbody_here%to_char()//DEN_SUFFIX//JPG_EXT
            ! skip picking if pre-picked in preproc
            if(spproj%os_mic%isthere(orimap(imic), 'mic_den') .and. spproj%os_mic%isthere(orimap(imic), 'mic_bin') ) then
                mic_den_names(imic) = spproj%os_mic%get_str(orimap(imic), 'mic_den')
                mic_bin_names(imic) = spproj%os_mic%get_str(orimap(imic), 'mic_bin')
                if( spproj%os_mic%isthere(orimap(imic), 'mic_diam') ) then
                    if (file_exists(spproj%os_mic%get_str(orimap(imic), 'mic_diam'))) then
                        call diams_file%new(spproj%os_mic%get_str(orimap(imic), 'mic_diam'), 1)
                        allocate(tmp(diams_file%get_nrecs_per_line()))
                            
                        call diams_file%readNextDataLine(tmp)
                        str_intg = spproj%os_mic%get_str(orimap(imic), 'intg')
                        write(logfhandle, *) ">>> FOUND PICK-PREPROCESSING FOR MICROGRAPH "//str_intg%to_char()&
                            &//". IMPORTED "//int2str(size(tmp))// " DIAMETERS"
                        call spproj%os_mic%delete_entry(orimap(imic), 'mic_diam')
                        call str_intg%kill
                    endif
                else
                    str_intg = spproj%os_mic%get_str(orimap(imic), 'intg')
                    write(logfhandle, *) ">>> FOUND PICK-PREPROCESSING FOR MICROGRAPH "//str_intg%to_char()&
                        &//". IMPORTED 0 DIAMETERS"
                    call str_intg%kill
                endif
                call spproj%os_mic%delete_entry(orimap(imic), 'mic_den')
                call spproj%os_mic%delete_entry(orimap(imic), 'mic_bin')
            else
                ! Segmentation & picking
                mic_bin_names(imic) = append2basename(micnames(imic), BIN_SUFFIX)
                call mic%new(micnames(imic), smpd, pcontrast, backgr=.true.)
                call picker%pick(mic, maxval(MOLDIAMS_PICK), thumbfname=thumb_names(imic), binfname=mic_bin_names(imic))
                call mic%kill
                if( picker%get_nboxes() == 0 ) cycle
                call picker%get_diameters(tmp)
            endif
            if(allocated(tmp)) then
                if( allocated(diams_arr) )then
                    diams_arr = [diams_arr(:), tmp(:)]
                else
                    allocate(diams_arr(size(tmp)), source=tmp)
                endif
                deallocate(tmp)
            endif
        end do
        call picker%kill
        call diams_file%kill
        ! diameter stats & box size estimation
        diams_arr = diams_arr + 2. * SMPD_SHRINK1 ! because of the 2X erosion in binarization
        call calc_stats(diams_arr, diam_stats)
        print *, 'CC diameter (in Angs) statistics'
        print *, 'avg diam: ', diam_stats%avg
        print *, 'med diam: ', diam_stats%med
        print *, 'sde diam: ', diam_stats%sdev
        print *, 'min diam: ', diam_stats%minv
        print *, 'max diam: ', diam_stats%maxv
        allocate(diam_means(NQ_DIAMS))
        allocate(diam_labels(size(diams_arr)))
        ! quantization of diameters
        call sortmeans(diams_arr, NQ_DIAMS, diam_means, diam_labels)
        ! Z-score of quantas
        mad = mad_gau(diams_arr, diam_stats%med)
        allocate(abs_z_scores(NQ_DIAMS), source=abs((diam_means - diam_stats%med) / mad))
        do i = 1, NQ_DIAMS
            print *, 'diam quanta '//int2str_pad(i,2)//', avg diam: ', diam_means(i),&
                &', % pop: ', 100 * real(count(diam_labels == i)) / real(size(diams_arr)),&
                &', abs(zscore): ', abs_z_scores(i)
        end do
        ! tresholding
        pop = 0
        do i = 2, NQ_DIAMS - 1
            if( abs_z_scores(i) < SIGMA_CRIT )then
                pop = pop + count(diam_labels == i)
                tmp = pack(diams_arr, mask=diam_labels == i)
                if( allocated(diams_arr_ts) )then
                    diams_arr_ts = [diams_arr_ts(:), tmp(:)]
                    deallocate(tmp)
                else
                    allocate(diams_arr_ts(size(tmp)), source=tmp)
                    deallocate(tmp)
                endif
            endif
        end do
        print *, 'thresholding, % of boxes: ', 100. * real(pop)/real(size(diams_arr))
        ! calculate diams stats after hybrid thresholding
        call calc_stats(diams_arr_ts, diam_stats)
        print *, 'CC diameter (in Angs) statistics after thresholding'
        print *, 'avg diam: ', diam_stats%avg
        print *, 'med diam: ', diam_stats%med
        print *, 'sde diam: ', diam_stats%sdev
        print *, 'min diam: ', diam_stats%minv
        print *, 'max diam: ', diam_stats%maxv
        ! box size estimate in pixels
        box_in_pix = find_magic_box(BOXFAC * nint(diam_stats%med/smpd))
        print *, 'box diam: ', box_in_pix * smpd
        ! mskdiam estimate in A
        mskdiam = min((real(box_in_pix) - COSMSKHALFWIDTH) * smpd, diam_stats%maxv)
        mskdiam = min(diam_stats%avg + SIGMA_CRIT_MSK * diam_stats%sdev, mskdiam)
        print *, 'msk diam: ', mskdiam
        ! re-pick with diameter constraints applied
        do imic = 1, mic_to
            boxfile = basename(fname_new_ext(micnames(imic),'box'))
            nptcls  = 0
            if( file_exists(mic_bin_names(imic)) )then ! an empty micrograph has none
                call find_ldim_nptcls(mic_bin_names(imic), ldim_bin, nframes)
                call mic_bin%new_bimg(ldim_bin, SMPD_SHRINK1)
                call mic_bin%read_bimg(mic_bin_names(imic), 1)
                call picker%repick(mic_bin, ldim_raw, smpd, [diam_stats%minv,diam_stats%maxv])
                nptcls = picker%get_nboxes()
            endif
            if( nptcls > 0 )then
                call picker%write_pos_and_diams(boxfile, nptcls, box_in_pix)
                call spproj%set_boxfile(orimap(imic), simple_abspath(boxfile), nptcls=nptcls)
            endif
            if( file_exists(mic_den_names(imic)) )then ! the preprocessing's denoised micrograph
                call read_mic(mic_den_names(imic), mic_den)
                call mic2thumb(mic_den, thumb_names(imic), l_neg=.true.) ! particles black
            endif
            if( file_exists(thumb_names(imic)) )then
                call spproj%os_mic%set(orimap(imic), 'thumb_den', simple_abspath(thumb_names(imic)))
            endif
        end do
        call picker%kill
        ! write output to disk
        call spproj%write_segment_inside('mic')
        if( allocated(orimap) ) deallocate(orimap)
        ! cleanup
        call mic_den%kill
        call mic_bin%kill_bimg
    end subroutine segdiampick_mics

end module simple_mini_stream_utils
