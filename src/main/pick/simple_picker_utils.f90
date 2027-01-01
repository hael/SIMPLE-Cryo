!@descr: routines for executing reference-based, segmentation-based, and Gaussian picking
module simple_picker_utils 
use simple_core_module_api
use simple_parameters, only: parameters
use simple_image,      only: image
use simple_pickref
use simple_picksegdiam
use simple_pick_mic,     only: pick_mic
use simple_pickref_bank, only: pickref_bank
implicit none

public :: exec_refpick, exec_segdiampick, exec_gaupick
private
#include "simple_local_flags.inc"

real,    parameter :: SMPD_SHRINK1 = 4.0, SMPD_SHRINK2 = 2.0
real,    parameter :: GAUSIG  = 2.5
integer, parameter :: OFFSET  = 3
logical, parameter :: L_WRITE = .false.
logical, parameter :: L_DEBUG = .false.

contains

    ! bank_coarse, bank_fine: the references at the two grids' samplings, made from pickrefs at the first micrograph
    ! boxes: the box file's lines, x y box box a column
    subroutine exec_refpick( params, micname, boxfile_out, thumb_den_out, smpd, nptcls, pickrefs, bank_coarse, bank_fine,&
        &dir_out, nboxes_max, boxes )
        class(parameters),                          intent(in)    :: params
        class(string),                              intent(in)    :: micname
        class(string),                              intent(out)   :: boxfile_out, thumb_den_out
        real,                                       intent(in)    :: smpd        ! sampling distance in A
        integer,                                    intent(out)   :: nptcls
        class(image),                               intent(in)    :: pickrefs(:) ! at the micrographs' sampling
        class(pickref_bank), target,                intent(inout) :: bank_coarse, bank_fine
        class(string),                              intent(in)    :: dir_out
        integer,             optional,              intent(in)    :: nboxes_max
        integer,             allocatable, optional, intent(out)   :: boxes(:,:)
        integer, allocatable :: boxes_written(:,:)
        type(pick_mic)          :: mic
        type(pickref)           :: refp, refp_refine
        type(string)            :: boxfile, fbody_here, ext, fname_thumb_den
        real                    :: maxdiam
        integer                 :: box
        logical                 :: l_roi, l_backgr_subtr
        integer(timer_int_kind) :: t_tot, t
        real(dp)                :: rt_write
        if( L_BENCH_GLOB ) t_tot = tic()
        fbody_here      = basename(micname)
        ext             = fname2ext(fbody_here)
        fbody_here      = get_fbody(fbody_here, ext)
        fname_thumb_den = fbody_here//DEN_SUFFIX//JPG_EXT
        boxfile         = basename(fname_new_ext(micname,'box'))
        boxfile         = dir_out//'/'//boxfile%to_char()
        fname_thumb_den = dir_out//'/'//fname_thumb_den%to_char()
        l_roi           = trim(params%pick_roi).eq.'yes'
        l_backgr_subtr  = l_roi .or. (trim(params%backgr_subtr).eq.'yes')
        call mic%new(micname, smpd, params%pcontrast, backgr=l_backgr_subtr)
        if( .not. bank_coarse%is_made() ) call bank_coarse%new(pickrefs, smpd, SMPD_SHRINK1)
        if( .not. bank_fine%is_made()   ) call bank_fine%new(pickrefs, smpd, SMPD_SHRINK2)
        call refp%new(mic, params%particle_density, bank_coarse, offset=OFFSET, roi=l_roi, nboxes_max=nboxes_max,&
            &thres=params%thres)
        call refp_refine%new(mic, params%particle_density, bank_fine, offset=1, nboxes_max=nboxes_max, thres=params%thres)
        call refp%refpick(mic, refp_refine)
        ! write
        if( L_BENCH_GLOB ) t = tic()
        maxdiam = refp%get_maxdiam() + refp%get_maxdiam() * BOX_EXP_FAC
        box     = find_larger_magic_box(round2even(maxdiam / smpd))
        call refp_refine%report_boxfile(box, smpd, boxfile, nptcls, boxes_written)
        if( present(boxes) ) call move_alloc(boxes_written, boxes)
        call refp%report_thumb_den(fname_thumb_den)
        if( nptcls == 0 )then
            boxfile_out   = ''
            thumb_den_out = ''
        else
            boxfile_out   = simple_abspath(boxfile)
            thumb_den_out = simple_abspath(fname_thumb_den)
        endif
        if( L_BENCH_GLOB )then
            rt_write = toc(t)
            call write_bench
        endif
        call refp%kill
        call refp_refine%kill
        call mic%kill

    contains

        subroutine write_bench
            use simple_bench_io, only: open_bench_report, write_process_bench_context, write_bench_total
            character(len=*), parameter :: PREFIX = 'pick'
            type(string) :: fname
            real(dp)     :: rt_tot, rt_mic, rt_coarse, rt_fine
            integer      :: fnr
            rt_tot = toc(t_tot)
            fname  = basename(micname)
            call open_bench_report(fnr, 'PICK', part=params%part, numlen=params%numlen)
            write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
            write(fnr,'(a,a)')  PREFIX//' micrograph                  : ', fname%to_char()
            call mic%bench_context(fnr, PREFIX)
            write(fnr,'(a,i0)') PREFIX//' particles                   : ', nptcls
            call refp%bench_context(fnr, PREFIX//' coarse grid')
            call refp_refine%bench_context(fnr, PREFIX//' fine grid')
            call write_process_bench_context(fnr, PREFIX, params%pid, nthr_glob)
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** TIMINGS (s) ***'
            call mic%bench_timings(fnr, PREFIX, rt_mic)
            call refp%bench_timings(fnr, PREFIX//' coarse', rt_coarse)
            call refp_refine%bench_timings(fnr, PREFIX//' fine', rt_fine)
            write(fnr,'(a,1x,f0.3)') PREFIX//' box file and thumbnail      :', rt_write
            call write_bench_total(fnr, PREFIX, rt_mic + rt_coarse + rt_fine + rt_write, rt_tot)
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** THREAD-SECONDS (summed over threads; not wall time) ***'
            call refp%bench_threads(fnr, PREFIX//' coarse')
            call refp_refine%bench_threads(fnr, PREFIX//' fine')
            call fclose(fnr)
        end subroutine write_bench

    end subroutine exec_refpick

    ! boxes: the box file's lines, x y box box a column
    subroutine exec_segdiampick( params, micname, boxfile_out, thumb_den_out, smpd, nptcls, moldiam_max, dir_out, boxes )
        class(parameters),              intent(in)  :: params
        class(string),                  intent(in)  :: micname
        class(string),                  intent(out) :: boxfile_out, thumb_den_out
        real,                           intent(in)  :: smpd ! sampling distance in A
        integer,                        intent(out) :: nptcls
        real,                           intent(in)  :: moldiam_max
        class(string),                  intent(in)  :: dir_out
        integer, allocatable, optional, intent(out) :: boxes(:,:)
        type(string)      :: boxfile, fbody_here, ext, fname_thumb_den
        type(pick_mic)    :: mic
        type(picksegdiam) :: picker
        fbody_here      = basename(micname)
        ext             = fname2ext(fbody_here)
        fbody_here      = get_fbody(fbody_here, ext)
        fname_thumb_den = fbody_here//DEN_SUFFIX//JPG_EXT
        boxfile = basename(fname_new_ext(micname,'box'))
        boxfile         = dir_out//'/'//boxfile%to_char()
        fname_thumb_den = dir_out//'/'//fname_thumb_den%to_char()
        call mic%new(micname, smpd, params%pcontrast, backgr=.true.)
        call picker%pick(mic, moldiam_max, thumbfname=fname_thumb_den)
        call picker%write_pos_and_diams(boxfile, nptcls, boxes=boxes)
        if( L_BENCH_GLOB ) call picker%write_bench(mic, params%part, params%numlen)
        call picker%kill
        call mic%kill
        if( nptcls == 0 )then
            boxfile_out   = ''
            thumb_den_out = ''
        else
            boxfile_out   = simple_abspath(boxfile)
            thumb_den_out = simple_abspath(fname_thumb_den)
        endif
    end subroutine exec_segdiampick

    ! boxes: the box file's lines, x y box box a column
    subroutine exec_gaupick( params, micname, boxfile_out, smpd, nptcls, dir_out, boxes )
        use simple_imgarr_utils, only: alloc_imgarr, dealloc_imgarr
        use simple_string_utils, only: str2real, parsestr
        class(parameters),              intent(inout) :: params
        class(string),                  intent(in)    :: micname
        class(string),                  intent(out)   :: boxfile_out
        real,                           intent(in)    :: smpd ! sampling distance in A
        integer,                        intent(out)   :: nptcls
        class(string),                  intent(in)    :: dir_out
        integer, allocatable, optional, intent(out)   :: boxes(:,:)
        integer,            allocatable         :: boxes_written(:,:)
        type(image),        allocatable         :: pickrefs(:)
        type(pickref),      allocatable         :: comprefp_refine(:)
        type(pickref_bank), allocatable, target :: banks_fine(:) ! a diameter's references at the fine grid's sampling
        type(pickref_bank), target              :: bank_coarse, bank_fine
        real,               allocatable         :: moldiams(:)
        character(len=4),   allocatable         :: moldiams_str(:)
        type(pick_mic) :: mic
        type(pickref)  :: refp, refp_refine
        type(string)   :: kind, boxfile
        real           :: maxdiam, sig, r, ang
        integer        :: box, i, istr, num_entries, nmoldiams, sel
        logical        :: l_roi, l_backgr_subtr, l_competitive
        boxfile = basename(fname_new_ext(micname,'box'))
        boxfile = dir_out//'/'//boxfile%to_char()
        l_roi          = trim(params%pick_roi).eq.'yes'
        l_backgr_subtr = l_roi .or. (trim(params%backgr_subtr).eq.'yes')
        l_competitive  = .false.
        call mic%new(micname, smpd, params%pcontrast, backgr=l_backgr_subtr)
        ! execution fork
        nmoldiams = 1
        if( params%nmoldiams > 1 )then
            ! array of diameters
            nmoldiams = params%nmoldiams
            box       = round2even((1.0+BOX_EXP_FAC)*params%moldiam_max/ smpd) + 2
            moldiams  = equispaced_vals(params%moldiam, params%moldiam_max, nmoldiams)
            call alloc_imgarr(1, [box, box,1], smpd, pickrefs)
            l_competitive  = .true.
        else if( (params%nmoldiams==1) .and. (params%interactive.eq.'yes') )then
            ! still relevant?
            box = round2even((1.0+BOX_EXP_FAC)*params%moldiam/ smpd) + 2
            sig = params%moldiam / (smpd * GAUSIG)
            call alloc_imgarr(1, [box, box,1], smpd, pickrefs)
            call pickrefs(1)%gauimg2D(sig, sig)
        else if( .not.(params%multi_moldiams.eq.'') )then
            ! multiple moldiam pick that uses multiple gaussians, generates .box file outputs
            istr        = 1
            num_entries = 0
            do
                if(params%multi_moldiams(istr:istr) .eq. ' ') then
                    num_entries = num_entries + 1
                    exit
                end if
                if(istr > len(params%multi_moldiams)) exit
                if(params%multi_moldiams(istr:istr) .eq. ',') then
                    num_entries = num_entries + 1
                end if
                istr = istr + 1
            end do
            ! parse moldiams from comma-separated string of numbers into real-valued array
            allocate(moldiams_str(num_entries))
            call parsestr(params%multi_moldiams,',',moldiams_str,nmoldiams)
            allocate(moldiams(nmoldiams))
            do i = 1, nmoldiams
                moldiams(i) = str2real(moldiams_str(i))
            end do
            deallocate(moldiams_str)
            box = round2even((1.0+BOX_EXP_FAC)*maxval(moldiams)/ smpd) + 2
            call alloc_imgarr(1, [box, box,1], smpd, pickrefs)
            l_competitive = .true.
        else
            ! single gaussian and optional shape
            kind = trim(params%pickkind)
            if(params%interactive == "yes") then
                if( params%ring == "yes" ) kind = 'ring'
            endif
            box = round2even((1.0+BOX_EXP_FAC)*params%moldiam/ smpd) + 2
            sig = params%moldiam / (smpd * GAUSIG)
            select case(kind%to_char())
                case('gau')
                    ! single gaussian
                    call alloc_imgarr(1, [box, box,1], smpd, pickrefs)
                    call pickrefs(1)%gauimg2D(sig, sig)
                case('disc')
                    ! small specimen in membrane patch
                    ! 1:gaussian, 2:top view, 3-8:sideviews
                    call alloc_imgarr(8, [box, box,1], smpd, pickrefs)
                    call pickrefs(1)%gauimg2D(sig, sig)
                    r = 0.5*params%moldiam/smpd - 1.0
                    pickrefs(2) = 1.
                    call pickrefs(2)%memoize_mask_coords
                    call pickrefs(2)%mask2D_soft(r, backgr=0.)
                    ang = 0.
                    do i = 3,8
                        call pickrefs(i)%disc_sideview([box, box,1], smpd, r)
                        if( ang > 0.5 ) call pickrefs(i)%rtsq(ang,0.,0.)
                        call pickrefs(i)%mask2D_hard(real(box/2-1))
                        ang = ang + 30.0
                    enddo
                case('ring')
                    ! TM complex/apoferritin-like shape
                    ! 1:gaussian, 2:near hollow ring
                    call alloc_imgarr(2, [box, box,1], smpd, pickrefs)
                    call pickrefs(1)%gauimg2D(sig, sig)
                    call pickrefs(2)%soft_ring([box,box,1], smpd, 0.5*params%moldiam/smpd)
                case DEFAULT
                    THROW_HARD('Unsupported picking mode: '//kind%to_char())
            end select
        endif
        ! Effective picking
        nptcls = 0
        if( l_competitive )then
            ! competitive picking
            allocate(comprefp_refine(nmoldiams), banks_fine(nmoldiams))
            do i = 1,nmoldiams
                ! reference
                sig = moldiams(i) / (smpd * GAUSIG)
                call pickrefs(1)%gauimg2D(sig, sig)
                call bank_coarse%new(pickrefs, smpd, SMPD_SHRINK1)
                call banks_fine(i)%new(pickrefs, smpd, SMPD_SHRINK2)
                ! pick
                call refp%new(mic, params%particle_density, bank_coarse, offset=OFFSET, roi=l_roi)
                call comprefp_refine(i)%new(mic, params%particle_density, banks_fine(i), offset=1)
                call refp%refpick(mic, comprefp_refine(i))
            enddo
            if( any(comprefp_refine(:)%get_nboxes() > 0) )then
                ! merge
                call multiref_merge(nmoldiams, comprefp_refine(:), sel)
                if( sel > 0 ) then
                    ! output
                    maxdiam = (1.0 + BOX_EXP_FAC ) * moldiams(sel)
                    box     = find_larger_magic_box(round2even(maxdiam / smpd))
                    call comprefp_refine(1)%report_boxfile(box, smpd, boxfile, nptcls, boxes_written)
                endif
            endif
            do i = 1,nmoldiams
                call comprefp_refine(i)%kill
                call banks_fine(i)%kill
            enddo
            deallocate(comprefp_refine, banks_fine)
        else
            ! Standard picking
            call bank_coarse%new(pickrefs, smpd, SMPD_SHRINK1)
            call bank_fine%new(pickrefs, smpd, SMPD_SHRINK2)
            call refp%new(mic, params%particle_density, bank_coarse, offset=OFFSET, roi=l_roi)
            call refp_refine%new(mic, params%particle_density, bank_fine, offset=1)
            call refp%refpick(mic, refp_refine)
            ! Output
            maxdiam = (1.0 + BOX_EXP_FAC ) * refp%get_maxdiam()
            box     = find_larger_magic_box(round2even(maxdiam / smpd))
            call refp_refine%report_boxfile(box, smpd, boxfile, nptcls, boxes_written)
            call refp_refine%kill
        endif
        ! boxfile
        if( nptcls == 0 )then
            boxfile_out = ''
        else
            boxfile_out = simple_abspath(boxfile)
        endif
        if( present(boxes) )then
            if( .not. allocated(boxes_written) ) allocate(boxes_written(4,0))
            call move_alloc(boxes_written, boxes)
        endif
        ! cleanup
        call refp%kill
        call bank_coarse%kill
        call bank_fine%kill
        call mic%kill
        call dealloc_imgarr(pickrefs)
    end subroutine exec_gaupick

end module simple_picker_utils
