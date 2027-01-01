!@descr: the abstract data type implementing the version of segmentation-based picking used in the stream
module simple_picksegdiam
use simple_core_module_api
use simple_image,          only: image
use simple_image_bin,      only: image_bin
use simple_linked_list,    only: linked_list, list_iterator
use simple_micproc,        only: flag_amorphous_carbon, carbon_draw_scope, binarize_mic_den
use simple_cascade_filter, only: cascade_filter
use simple_pick_mic,       only: pick_mic
implicit none

public :: picksegdiam
private
#include "simple_local_flags.inc"

real,             parameter :: SMPD_SHRINK1 = 4.0                         ! the segmentation's sampling (A)
real,             parameter :: FRAC_FG      = 0.17
real,             parameter :: EROSION      = 2. * SMPD_SHRINK1           ! added back to a measured diameter for the erosion (A)
real,             parameter :: DIAM_MIN     = 3. * SMPD_SHRINK1 + EROSION ! the smallest diameter picked (A)
! the steps of a pick in the order of the SEGPICK record, which times them after the micrograph's own lines, the
! cascade's after the first
character(len=*), parameter :: SEGPICK_STEPS(7) = [character(len=26) :: 'carbon', 'threshold', 'erosion',&
    &'background component', 'labels', 'measures', 'writes']
integer,          parameter :: I_CARBON = 1, I_THRES = 2, I_LABELS = 5, I_MEASURES = 6, I_WRITES = 7

! instance
type picksegdiam
    private
    real                 :: moldiam_max
    real                 :: smpd_raw = 0. ! sampling of the micrograph the positions refer to (A)
    type(linked_list)    :: diameters, xpos, ypos
    type(cascade_filter) :: cascade       ! the filter cascade, with the seconds of its last apply
    ! benchmarking (L_BENCH_GLOB): the last pick's micrograph, sizes, carbon and components, and its wall seconds
    type(string)         :: micname
    integer              :: ldim(2) = 0, nccs = 0
    real                 :: carbon_pct = 0.
    real(dp)             :: rt_steps(size(SEGPICK_STEPS)) = 0._dp, rt_tot = 0._dp
  contains
    procedure          :: pick
    procedure          :: repick
    procedure, private :: keep_ccs
    procedure          :: get_nboxes
    procedure          :: get_diameters
    procedure          :: write_pos_and_diams
    procedure          :: write_bench
    procedure          :: kill
end type picksegdiam

contains

    ! picks mic at SMPD_SHRINK1: its carbon flagged, the cascade, the binary image, and the components whose diameter
    ! lies in [DIAM_MIN, moldiam_max]; the products named are written at the end
    subroutine pick( self, mic, moldiam_max, thumbfname, denfname, binfname, empty )
        use simple_gui_utils, only: mic2thumb
        use simple_timer,     only: clock_count, clock_seconds_since
        class(picksegdiam),      intent(inout) :: self
        class(pick_mic),         intent(inout) :: mic
        real,                    intent(in)    :: moldiam_max ! (A)
        class(string), optional, intent(in)    :: thumbfname  ! thumbnail of the denoised micrograph (particles black)
        class(string), optional, intent(in)    :: denfname, binfname
        logical,       optional, intent(out)   :: empty
        logical, allocatable :: picking_mask(:,:), keep(:)
        type(image)             :: mic_den
        type(image_bin)         :: mic_shrink, mic_bin, img_cc
        integer                 :: ldim(3), nmasked
        integer(timer_int_kind) :: t0, t
        t0 = clock_count()
        call self%kill
        self%micname     = mic%get_name()
        self%moldiam_max = moldiam_max
        self%smpd_raw    = mic%get_smpd()
        if(present(empty)) empty = mic%is_empty()
        if( mic%is_empty() )then
            call dealloc_objs
            return
        endif
        call mic%resample(SMPD_SHRINK1, mic_shrink)
        t0 = clock_count() ! the pick's own seconds from here: the micrograph's are its lines of the record
        ldim      = mic_shrink%get_ldim()
        self%ldim = ldim(1:2)
        t = clock_count()
        call flag_amorphous_carbon(mic_shrink, picking_mask, carbon_draw_scope(self%micname))
        nmasked = count(.not.picking_mask)
        self%rt_steps(I_CARBON) = clock_seconds_since(t)
        self%carbon_pct = 100. * (real(nmasked) / real(product(ldim)))
        write(logfhandle,'(a,f5.1)')  '>>> % AMORPHOUS CARBON IDENTIFIED: ', self%carbon_pct
        if( real(nmasked) > 0.98 * real(product(ldim)) )then
            call dealloc_objs
            return
        endif
        call self%cascade%new
        call self%cascade%apply(mic_shrink, mic_den)
        call binarize_mic_den(mic_shrink, FRAC_FG, mic_bin, self%rt_steps(I_THRES:I_THRES+2))
        write(logfhandle,'(a)')  '>>> BINARIZATION, CONNECTED COMPONENT IDENTIFICATION, DIAMETER ESTIMATION'
        t = clock_count()
        if( nmasked > 0 ) call mic_bin%apply_mask(picking_mask)
        call mic_bin%find_ccs(img_cc)
        call img_cc%get_nccs(self%nccs)
        self%rt_steps(I_LABELS) = clock_seconds_since(t)
        t = clock_count()
        call self%keep_ccs(img_cc, [DIAM_MIN, moldiam_max], mic%get_ldim(), keep)
        self%rt_steps(I_MEASURES) = clock_seconds_since(t)
        t = clock_count()
        if( present(denfname) )then
            call mic_den%write(denfname)
            write(logfhandle,'(a)')  '>>> DENOISED MICROGRAPH: '//denfname%to_char()
        endif
        if( present(thumbfname) ) call mic2thumb(mic_den, thumbfname, l_neg=.true.) ! transforms mic_den
        if( present(binfname) )then
            if( self%nccs > 0 ) call mic_bin%set_imat(kept_binary(img_cc, keep))
            call mic_bin%write(binfname)
        endif
        self%rt_steps(I_WRITES) = clock_seconds_since(t)
        call dealloc_objs
        write(logfhandle,'(a)')  ''
    contains

        subroutine dealloc_objs
            call mic_shrink%kill_bimg
            call mic_den%kill
            call mic_bin%kill_bimg
            call img_cc%kill_bimg
            self%rt_tot = clock_seconds_since(t0)
        end subroutine dealloc_objs

    end subroutine pick

    ! picks again from bin, the binary image of an earlier pick: its components whose diameter lies in diam_range (A), at
    ! their positions in the micrograph of ldim_raw pixels at smpd_raw
    subroutine repick( self, bin, ldim_raw, smpd_raw, diam_range )
        class(picksegdiam), intent(inout) :: self
        class(image_bin),   intent(inout) :: bin
        integer,            intent(in)    :: ldim_raw(3)
        real,               intent(in)    :: smpd_raw
        real,               intent(in)    :: diam_range(2)
        logical, allocatable :: keep(:)
        type(image_bin) :: img_cc
        call self%kill
        self%smpd_raw = smpd_raw
        call bin%find_ccs(img_cc)
        call img_cc%get_nccs(self%nccs)
        if( self%nccs > 0 ) write(logfhandle,'(a)') '>>> RE-ESTIMATION OF CONNECTED COMPONENT MASS CENTERS & SIZE EXCLUSION'
        call self%keep_ccs(img_cc, diam_range, ldim_raw, keep)
        call img_cc%kill_bimg
    end subroutine repick

    ! keep flags the components of the label image img_cc whose diameter, the erosion's added back, lies in diam_range
    ! (A); their diameters as measured and their centres (pixels of the micrograph of ldim_raw, base 0) become picks
    subroutine keep_ccs( self, img_cc, diam_range, ldim_raw, keep )
        class(picksegdiam),   intent(inout) :: self
        class(image_bin),     intent(in)    :: img_cc
        real,                 intent(in)    :: diam_range(2)
        integer,              intent(in)    :: ldim_raw(3)
        logical, allocatable, intent(out)   :: keep(:)
        integer, allocatable :: sizes(:)
        real,    allocatable :: masscens(:,:), diams(:)
        real    :: scale, diam
        integer :: pos(2), icc
        allocate(keep(self%nccs), source=.false.)
        if( self%nccs == 0 ) return
        scale = self%smpd_raw / SMPD_SHRINK1
        call img_cc%measure_ccs(self%nccs, sizes, masscens, diams)
        do icc = 1,self%nccs
            diam      = diams(icc) + EROSION
            keep(icc) = diam >= diam_range(1) .and. diam <= diam_range(2)
            if( .not. keep(icc) ) cycle
            call self%diameters%push_back(diams(icc))
            pos = nint(masscens(:,icc)/scale) + ldim_raw(1:2)/2 ! base 0
            call self%xpos%push_back(pos(1))
            call self%ypos%push_back(pos(2))
        enddo
    end subroutine keep_ccs

    ! the binary image of the components of the label image img_cc that keep holds .true.
    function kept_binary( img_cc, keep ) result( bin )
        class(image_bin), intent(inout) :: img_cc
        logical,          intent(in)    :: keep(:)
        integer, allocatable :: bin(:,:,:)
        integer :: i, j
        call img_cc%get_imat(bin)
        do j = 1,size(bin,2)
            do i = 1,size(bin,1)
                if( bin(i,j,1) > 0 )then
                    if( keep(bin(i,j,1)) )then
                        bin(i,j,1) = 1
                    else
                        bin(i,j,1) = 0
                    endif
                endif
            enddo
        enddo
    end function kept_binary

    ! Getters

    integer function get_nboxes( self )
        class(picksegdiam), intent(in) :: self
        get_nboxes = self%diameters%size()
    end function get_nboxes

    subroutine get_diameters( self, arr )
        class(picksegdiam), intent(in)    :: self
        real, allocatable,  intent(inout) :: arr(:)
        class(*), allocatable :: any
        type(list_iterator) :: diams_iter
        real                :: areal
        integer             :: i, n
        if( allocated(arr) ) deallocate(arr)
        n = self%diameters%size()
        if( n == 0 ) return
        allocate(arr(n))
        i = 0
        diams_iter = self%diameters%begin()
        do while (diams_iter%has_value())
            i = i + 1
            call diams_iter%getter(any)
            select type(any)
                type is (real(kind(areal)))
                    arr(i) = any
            end select
            call diams_iter%next()
        end do
    end subroutine get_diameters

    ! for writing coordinates & diameters; boxes: the file's lines, x y box box a column
    subroutine write_pos_and_diams( self, fname, nptcls, box, boxes )
        class(picksegdiam),             intent(in)    :: self
        class(string),                  intent(in)    :: fname
        integer,                        intent(inout) :: nptcls
        integer, optional,              intent(in)    :: box
        integer, allocatable, optional, intent(out)   :: boxes(:,:)
        real,     allocatable :: diams(:)
        class(*), allocatable :: any
        type(list_iterator) :: xpos_iter, ypos_iter
        integer             :: i, funit, iostat, x,y, box_here
        nptcls = self%diameters%size()
        if( present(boxes) ) allocate(boxes(4,nptcls))
        if( nptcls == 0 ) return
        if( present(box) )then
            box_here = box
        else
            box_here = round2even(BOX_EXP_FAC*self%moldiam_max/self%smpd_raw)
        endif
        allocate(diams(nptcls),source=0.)
        call self%get_diameters(diams)
        call fopen(funit, status='REPLACE', action='WRITE', file=fname, iostat=iostat)
        xpos_iter = self%xpos%begin()
        ypos_iter = self%ypos%begin()
        i = 0
        do while (xpos_iter%has_value())
            i = i + 1
            call xpos_iter%getter(any)
            select type(any)
                type is (integer(kind(i)))
                    x = any
            end select
            call ypos_iter%getter(any)
            select type(any)
                type is (integer(kind(i)))
                    y = any
            end select
            x = x - box_here/2
            y = y - box_here/2
            write(funit,'(4I7,2F8.1)') x, y, box_here, box_here, diams(i)
            if( present(boxes) ) boxes(:,i) = [x, y, box_here, box_here]
            call xpos_iter%next()
            call ypos_iter%next()
        end do
        call fclose(funit)
        if(allocated(diams)) deallocate(diams)
        if(allocated(any)  ) deallocate(any)
    end subroutine write_pos_and_diams

    ! The SEGPICK record of the last pick, made on mic: the micrograph, its sizes, carbon, components and picks, and
    ! the wall seconds by step, the micrograph's first
    subroutine write_bench( self, mic, part, numlen )
        use simple_bench_io, only: open_bench_report, write_process_bench_context, write_bench_total
        class(picksegdiam), intent(in) :: self
        class(pick_mic),    intent(in) :: mic
        integer,            intent(in) :: part, numlen
        character(len=*), parameter :: PREFIX = 'segpick'
        type(string) :: fname
        real(dp)     :: rt_mic, rt_cascade
        integer      :: fnr, i
        fname = basename(self%micname)
        call open_bench_report(fnr, 'SEGPICK', part=part, numlen=numlen)
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)')       PREFIX//' micrograph                  : ', fname%to_char()
        call mic%bench_context(fnr, PREFIX)
        write(fnr,'(a,i0,a,i0)') PREFIX//' picking size                : ', self%ldim(1), ' x ', self%ldim(2)
        write(fnr,'(a,f0.1)')    PREFIX//' amorphous carbon (%)        : ', self%carbon_pct
        write(fnr,'(a,i0)')      PREFIX//' components                  : ', self%nccs
        write(fnr,'(a,i0)')      PREFIX//' particles                   : ', self%get_nboxes()
        call write_process_bench_context(fnr, PREFIX, get_process_id(), nthr_glob)
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** TIMINGS (s) ***'
        call mic%bench_timings(fnr, PREFIX, rt_mic)
        do i = 1,size(SEGPICK_STEPS)
            write(fnr,'(a,1x,f0.3)') PREFIX//' '//SEGPICK_STEPS(i)//'  :', self%rt_steps(i)
            if( i == I_CARBON ) call self%cascade%bench_timings(fnr, PREFIX, rt_cascade)
        end do
        call write_bench_total(fnr, PREFIX, rt_mic + sum(self%rt_steps) + rt_cascade, rt_mic + self%rt_tot)
        call fclose(fnr)
    end subroutine write_bench

    subroutine kill( self )
        class(picksegdiam), intent(inout) :: self
        self%moldiam_max = 0.
        self%smpd_raw    = 0.
        call self%diameters%kill
        call self%xpos%kill
        call self%ypos%kill
        call self%micname%kill
        call self%cascade%kill
        self%ldim        = 0
        self%nccs        = 0
        self%carbon_pct  = 0.
        self%rt_steps    = 0._dp
        self%rt_tot      = 0._dp
    end subroutine kill

end module simple_picksegdiam
