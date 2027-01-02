!@descr: utilities for running the mini batch version of the stream
module simple_mini_stream_utils
use simple_core_module_api
use simple_micproc
use simple_sp_project,         only: sp_project
use simple_picksegdiam,        only: picksegdiam, write_diams_file
use simple_pick_mic,           only: pick_mic
use simple_parameters,         only: parameters
use simple_image,              only: image
use simple_cmdline,            only: cmdline
use simple_gui_utils,          only: mic2thumb
use simple_segdiam_bin_picker, only: MOLDIAMS_PICK, prepicked, take_prepicks
use simple_defs_pick,          only: SEGPICK_EMPTY, SEGPICK_CARBON
implicit none
#include "simple_local_flags.inc"

contains

    ! The first picks of the preprocessing, handed on in each micrograph's row: mic_ndiam, the number of diameters found,
    ! whenever the micrograph was picked, and the names of the files the pick wrote (mic_den, mic_bin, mic_diam); an
    ! empty micrograph's state is 0. part and numlen name the file of the SEGPICK records
    subroutine segdiampick_preprocess( spproj, pcontrast, outdir, part, numlen )
        class(sp_project), intent(inout) :: spproj
        character(len=*),  intent(in)    :: pcontrast
        class(string),     intent(in)    :: outdir
        integer,           intent(in)    :: part, numlen
        type(pick_mic)    :: mic
        type(picksegdiam) :: picker
        type(string)      :: mic_name, mic_den_name, mic_bin_name, mic_diam_name
        integer           :: imic, nptcls, outcome
        real              :: smpd
        ! parse project
        smpd = spproj%get_smpd()
        if( .not. spproj%os_mic%isthere(1, 'intg')) return
        ! diameter estimation
        call picker%new(maxval(MOLDIAMS_PICK))
        call mic%new(pcontrast, backgr=.true.)
        do imic = 1, spproj%os_mic%get_noris()
            if( .not. spproj%os_mic%isthere(imic, 'intg')) cycle
            if( spproj%os_mic%get(imic, 'state') < 1.0 )   cycle
            ! Segmentation & picking
            call spproj%os_mic%getter(imic, 'intg', mic_name)
            mic_den_name  = filepath(outdir, append2basename(mic_name, DEN_SUFFIX))
            mic_bin_name  = filepath(outdir, append2basename(mic_name, BIN_SUFFIX))
            mic_diam_name = swap_suffix(mic_name, TXT_EXT, '.mrc')
            mic_diam_name = filepath(outdir, append2basename(mic_diam_name, DIAMS_SUFFIX))
            call mic%load(mic_name, smpd)
            call picker%pick(mic, outcome, denfname=mic_den_name, binfname=mic_bin_name)
            if( L_BENCH_GLOB ) call picker%write_bench(mic, part, numlen)
            if( outcome == SEGPICK_EMPTY )then
                ! empty micrograph -> state=0
                call spproj%os_mic%set(imic, 'state', 0)
                cycle
            endif
            if( outcome /= SEGPICK_CARBON )then ! the pick wrote its images
                call spproj%os_mic%set(imic, 'mic_den',  mic_den_name)
                call spproj%os_mic%set(imic, 'mic_bin',  mic_bin_name)
            endif
            call spproj%os_mic%set(imic, 'mic_ndiam', picker%get_nboxes())
            if( picker%get_nboxes() == 0 ) cycle
            call picker%write_pos_and_diams(mic_diam_name, nptcls)
            call spproj%os_mic%set(imic, 'mic_diam', mic_diam_name)
        end do
        call picker%kill
        call mic%kill
        call mic_name%kill
        call mic_den_name%kill
        call mic_bin_name%kill
        call mic_diam_name%kill
    end subroutine segdiampick_preprocess

    ! The box and mask diameter from the diameters of the first mic_to micrographs, picked here or by the preprocessing,
    ! and each micrograph's box file of the picks whose diameter lies in the selected range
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
        type(string), allocatable :: micnames(:), mic_den_names(:), thumb_names(:)
        integer,      allocatable :: diam_labels(:), orimap(:), centres(:,:), mic_centres(:,:), first(:)
        real,         allocatable :: diams_arr(:), diams_arr_ts(:), tmp(:), mic_diams(:)
        real,         allocatable :: diam_means(:), abs_z_scores(:)
        logical,      allocatable :: selected(:)
        type(string)       :: boxfile, fbody_here, ext
        type(pick_mic)     :: mic
        type(picksegdiam)  :: picker
        type(image)        :: mic_den
        type(stats_struct) :: diam_stats
        integer            :: nmics, imic, pop, nptcls, i, outcome
        real               :: mad, smpd
        ! parse project
        smpd = spproj%get_smpd()
        call spproj%get_mics_table(micnames, orimap)
        nmics = size(micnames)
        if( mic_to > nmics )then
            THROW_WARN('mic_to out of range, setting current mic_to='//int2str(mic_to)//', to nmics='//int2str(nmics))
            mic_to = nmics
        endif
        allocate(mic_den_names(mic_to), thumb_names(mic_to), first(mic_to+1))
        allocate(centres(2,0), diams_arr(0))
        ! diameter estimation: the picks of every micrograph, held for the box files
        call picker%new(maxval(MOLDIAMS_PICK))
        call mic%new(pcontrast, backgr=.true.)
        do imic = 1, mic_to
            fbody_here        = basename(micnames(imic))
            ext               = fname2ext(fbody_here)
            fbody_here        = get_fbody(fbody_here, ext)
            thumb_names(imic) = fbody_here%to_char()//DEN_SUFFIX//JPG_EXT
            first(imic)       = size(diams_arr) + 1
            ! skip picking if pre-picked in preproc
            if( prepicked(spproj, orimap(imic)) )then
                call take_prepicks(spproj, orimap(imic), mic_centres, mic_diams, mic_den_names(imic))
            else
                ! Segmentation & picking
                mic_den_names(imic) = ''
                call mic%load(micnames(imic), smpd)
                call picker%pick(mic, outcome, thumbfname=thumb_names(imic))
                mic_centres = picker%get_centres()
                mic_diams   = picker%get_diameters()
            endif
            centres   = reshape([centres, mic_centres], [2, size(centres,2) + size(mic_centres,2)])
            diams_arr = [diams_arr, mic_diams]
        end do
        first(mic_to+1) = size(diams_arr) + 1
        call picker%kill
        call mic%kill
        ! diameter stats & box size estimation
        tmp = diams_arr + 2. * SMPD_SHRINK1 ! because of the 2X erosion in binarization
        call calc_stats(tmp, diam_stats)
        print *, 'CC diameter (in Angs) statistics'
        print *, 'avg diam: ', diam_stats%avg
        print *, 'med diam: ', diam_stats%med
        print *, 'sde diam: ', diam_stats%sdev
        print *, 'min diam: ', diam_stats%minv
        print *, 'max diam: ', diam_stats%maxv
        allocate(diam_means(NQ_DIAMS))
        allocate(diam_labels(size(tmp)))
        ! quantization of diameters
        call sortmeans(tmp, NQ_DIAMS, diam_means, diam_labels)
        ! Z-score of quantas
        mad = mad_gau(tmp, diam_stats%med)
        allocate(abs_z_scores(NQ_DIAMS), source=abs((diam_means - diam_stats%med) / mad))
        do i = 1, NQ_DIAMS
            print *, 'diam quanta '//int2str_pad(i,2)//', avg diam: ', diam_means(i),&
                &', % pop: ', 100 * real(count(diam_labels == i)) / real(size(tmp)),&
                &', abs(zscore): ', abs_z_scores(i)
        end do
        ! tresholding
        pop = 0
        allocate(diams_arr_ts(0))
        do i = 2, NQ_DIAMS - 1
            if( abs_z_scores(i) < SIGMA_CRIT )then
                pop = pop + count(diam_labels == i)
                diams_arr_ts = [diams_arr_ts, pack(tmp, mask=diam_labels == i)]
            endif
        end do
        print *, 'thresholding, % of boxes: ', 100. * real(pop)/real(size(tmp))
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
        ! each micrograph's box file: its picks whose diameter, the erosion added back, lies in the selected range
        do imic = 1, mic_to
            boxfile     = basename(fname_new_ext(micnames(imic),'box'))
            mic_diams   = diams_arr(first(imic):first(imic+1)-1)
            mic_centres = centres(:,first(imic):first(imic+1)-1)
            selected    = mic_diams + 2. * SMPD_SHRINK1 >= diam_stats%minv .and. mic_diams + 2. * SMPD_SHRINK1 <= diam_stats%maxv
            nptcls      = count(selected)
            if( nptcls > 0 )then
                call write_diams_file(boxfile, reshape(pack(mic_centres, spread(selected, 1, 2)), [2, nptcls]),&
                    &pack(mic_diams, selected), box_in_pix)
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
        ! write output to disk
        call spproj%write_segment_inside('mic')
        if( allocated(orimap) ) deallocate(orimap)
        ! cleanup
        call mic_den%kill
    end subroutine segdiampick_mics

end module simple_mini_stream_utils
