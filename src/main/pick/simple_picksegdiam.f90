!@descr: segmentation picking as the stream runs it, and the diameters' file its picks are handed on in
module simple_picksegdiam
use simple_core_module_api
use simple_image,          only: image
use simple_image_bin,      only: image_bin
use simple_micproc,        only: binarize_mic_den
use simple_carbon_flags,   only: carbon_flags
use simple_cascade_filter, only: cascade_filter
use simple_pick_mic,       only: pick_mic
use simple_defs_pick,      only: SEGPICK_EMPTY, SEGPICK_CARBON, SEGPICK_NO_COMPONENT, SEGPICK_NONE_ACCEPTED, SEGPICK_PICKS
implicit none

public :: picksegdiam, write_diams_file, read_diams_file, diams_as_written
private
#include "simple_local_flags.inc"

real,             parameter :: SMPD_SHRINK1 = 4.0                         ! the segmentation's sampling (A)
real,             parameter :: FRAC_FG      = 0.17
real,             parameter :: EROSION      = 2. * SMPD_SHRINK1           ! added back to a measured diameter for the erosion (A)
real,             parameter :: DIAM_MIN     = 3. * SMPD_SHRINK1 + EROSION ! the smallest diameter picked (A)
! the steps of a pick in the order of the SEGPICK record, which times them after the micrograph's own lines, the
! cascade's after the carbon; geometry is the building of its state, 0 for a later micrograph
character(len=*), parameter :: SEGPICK_STEPS(8) = [character(len=26) :: 'geometry', 'carbon', 'threshold', 'erosion',&
    &'background component', 'labels', 'measures', 'writes']
integer,          parameter :: I_GEOMETRY = 1, I_CARBON = 2, I_THRES = 3, I_LABELS = 6, I_MEASURES = 7, I_WRITES = 8
character(len=*), parameter :: DIAMS_FMT = '(4I7,2F8.1)'                  ! a line of the diameters' file: x y box box diameter

! instance
type picksegdiam
    private
    real                 :: moldiam_max = 0. ! the largest diameter picked (A)
    ! the geometry: the micrographs' size and sampling, and the state whose size follows from them
    integer              :: ldim_raw(3) = 0  ! the micrographs' size (pixels)
    real                 :: smpd_raw    = 0. ! their sampling, the centres' (A)
    type(image)          :: mic_shrink       ! the micrograph at the segmentation's sampling, filtered in place
    type(image)          :: mic_den          ! the denoised micrograph, for viewing
    type(image_bin)      :: mic_bin          ! the binary micrograph
    logical, allocatable :: carbon_free(:,:) ! its pixels free of carbon
    type(carbon_flags)   :: carbon
    type(cascade_filter) :: cascade          ! the filter cascade, with the seconds of its last apply
    ! the last pick's picks: their centres and diameters
    integer, allocatable :: centres(:,:)     ! (2, picks): pixels of the micrograph, base 0
    real,    allocatable :: diams(:)         ! as measured, the erosion not added back (A)
    ! benchmarking (L_BENCH_GLOB): the last pick's micrograph, picking size, carbon and components, and its wall seconds
    type(string)         :: micname
    integer              :: ldim(2) = 0, nccs = 0
    real                 :: carbon_pct = 0.
    real(dp)             :: rt_steps(size(SEGPICK_STEPS)) = 0._dp, rt_tot = 0._dp
    ! the builds of the geometry's state and the micrographs picked over the picker's life, and the bytes of the last
    ! pick's components
    integer              :: ngeom_builds = 0, nmics = 0
    integer(int64)       :: mic_bytes = 0_int64
    logical              :: exists    = .false.
  contains
    procedure          :: new
    procedure          :: pick
    procedure, private :: fit
    procedure, private :: keep_ccs
    procedure          :: get_nboxes
    procedure          :: get_centres
    procedure          :: get_diameters
    procedure          :: write_pos_and_diams
    procedure          :: write_bench
    procedure          :: kill
end type picksegdiam

contains

    ! a picker of the components whose diameter, the erosion added back, lies from DIAM_MIN to moldiam_max (A); the
    ! first micrograph picked builds the state of its geometry, one of another size or sampling builds it anew
    subroutine new( self, moldiam_max )
        class(picksegdiam), intent(inout) :: self
        real,               intent(in)    :: moldiam_max
        call self%kill
        self%moldiam_max = moldiam_max
        allocate(self%centres(2,0), self%diams(0))
        self%exists = .true.
    end subroutine new

    ! picks mic at SMPD_SHRINK1: its carbon flagged, the cascade, the binary image, and the components whose diameter
    ! lies in range; outcome is what the pick found (SEGPICK_*), the picks its result; the products named are written
    ! for a micrograph neither empty nor rejected for carbon
    subroutine pick( self, mic, outcome, thumbfname, denfname, binfname )
        use simple_gui_utils, only: mic2thumb
        use simple_timer,     only: clock_count, clock_seconds_since
        class(picksegdiam),      intent(inout) :: self
        class(pick_mic),         intent(inout) :: mic
        integer,                 intent(out)   :: outcome
        class(string), optional, intent(in)    :: thumbfname ! thumbnail of the denoised micrograph (particles black)
        class(string), optional, intent(in)    :: denfname, binfname
        logical, allocatable :: keep(:)
        type(image_bin)         :: img_cc
        integer                 :: ldim(3), nmasked
        integer(timer_int_kind) :: t0, t
        t0 = clock_count()
        if( .not. self%exists ) THROW_HARD('the picker is not made; pick')
        ! the last pick's values go
        deallocate(self%centres, self%diams)
        allocate(self%centres(2,0), self%diams(0))
        self%micname    = mic%get_name()
        self%ldim       = 0
        self%nccs       = 0
        self%carbon_pct = 0.
        self%rt_steps   = 0._dp
        self%nmics      = self%nmics + 1
        call self%cascade%clear_timings
        if( mic%is_empty() )then
            call finish(SEGPICK_EMPTY)
            return
        endif
        call mic%resample(SMPD_SHRINK1, self%mic_shrink)
        t0 = clock_count() ! the pick's own seconds from here: the micrograph's are its lines of the record
        call self%fit(mic)
        self%rt_steps(I_GEOMETRY) = clock_seconds_since(t0)
        ldim      = self%mic_shrink%get_ldim()
        self%ldim = ldim(1:2)
        t = clock_count()
        call self%carbon%flag(self%mic_shrink, self%micname, self%carbon_free)
        nmasked = count(.not.self%carbon_free)
        self%rt_steps(I_CARBON) = clock_seconds_since(t)
        self%carbon_pct = 100. * (real(nmasked) / real(product(self%ldim)))
        write(logfhandle,'(a,f5.1)')  '>>> % AMORPHOUS CARBON IDENTIFIED: ', self%carbon_pct
        if( real(nmasked) > 0.98 * real(product(self%ldim)) )then
            call finish(SEGPICK_CARBON)
            return
        endif
        call self%cascade%apply(self%mic_shrink, self%mic_den)
        call binarize_mic_den(self%mic_shrink, FRAC_FG, self%mic_bin, self%rt_steps(I_THRES:I_THRES+2))
        write(logfhandle,'(a)')  '>>> BINARIZATION, CONNECTED COMPONENT IDENTIFICATION, DIAMETER ESTIMATION'
        t = clock_count()
        if( nmasked > 0 ) call self%mic_bin%apply_mask(self%carbon_free)
        call self%mic_bin%find_ccs(img_cc)
        call img_cc%get_nccs(self%nccs)
        self%rt_steps(I_LABELS) = clock_seconds_since(t)
        t = clock_count()
        call self%keep_ccs(img_cc, [DIAM_MIN, self%moldiam_max], keep)
        self%rt_steps(I_MEASURES) = clock_seconds_since(t)
        t = clock_count()
        if( present(denfname) )then
            call self%mic_den%write(denfname)
            write(logfhandle,'(a)')  '>>> DENOISED MICROGRAPH: '//denfname%to_char()
        endif
        if( present(thumbfname) ) call mic2thumb(self%mic_den, thumbfname, l_neg=.true.) ! transforms mic_den
        if( present(binfname) )then
            if( self%nccs > 0 ) call self%mic_bin%set_imat(kept_binary(img_cc, keep))
            call self%mic_bin%write(binfname)
        endif
        self%rt_steps(I_WRITES) = clock_seconds_since(t)
        if( self%nccs == 0 )then
            call finish(SEGPICK_NO_COMPONENT)
        else if( size(self%diams) == 0 )then
            call finish(SEGPICK_NONE_ACCEPTED)
        else
            call finish(SEGPICK_PICKS)
        endif
        write(logfhandle,'(a)')  ''
    contains

        subroutine finish( what )
            use simple_imgarr_utils, only: image_bytes
            integer, intent(in) :: what
            outcome        = what
            self%mic_bytes = image_bytes(img_cc)
            call img_cc%kill_bimg
            self%rt_tot = clock_seconds_since(t0)
        end subroutine finish

    end subroutine pick

    ! the state of the geometry of mic, resampled into mic_shrink: the one at hand if of its size and sampling, else the
    ! images, the carbon flags and the cascade made at the segmentation's size and sampling
    subroutine fit( self, mic )
        class(picksegdiam), intent(inout) :: self
        class(pick_mic),    intent(in)    :: mic
        integer :: ldim(3)
        real    :: smpd
        if( all(mic%get_ldim() == self%ldim_raw) )then
            if( mic%get_smpd() == self%smpd_raw ) return
        endif
        ldim = self%mic_shrink%get_ldim()
        smpd = self%mic_shrink%get_smpd()
        call self%mic_den%new(ldim, smpd)
        call self%mic_bin%new_bimg(ldim, smpd)
        if( allocated(self%carbon_free) ) deallocate(self%carbon_free)
        allocate(self%carbon_free(ldim(1),ldim(2)))
        call self%carbon%new(ldim(1:2), smpd)
        call self%cascade%new(ldim(1:2))
        self%ldim_raw     = mic%get_ldim()
        self%smpd_raw     = mic%get_smpd()
        self%ngeom_builds = self%ngeom_builds + 1
    end subroutine fit

    ! keep flags the components of the label image img_cc whose diameter, the erosion's added back, lies in diam_range
    ! (A); their diameters as measured and their centres (pixels of the micrograph, base 0) become picks
    subroutine keep_ccs( self, img_cc, diam_range, keep )
        class(picksegdiam),   intent(inout) :: self
        class(image_bin),     intent(in)    :: img_cc
        real,                 intent(in)    :: diam_range(2)
        logical, allocatable, intent(out)   :: keep(:)
        integer, allocatable :: sizes(:)
        real,    allocatable :: masscens(:,:), diams(:)
        real    :: scale, diam
        integer :: icc, ipick
        allocate(keep(self%nccs), source=.false.)
        if( self%nccs == 0 ) return
        scale = self%smpd_raw / SMPD_SHRINK1
        call img_cc%measure_ccs(self%nccs, sizes, masscens, diams)
        do icc = 1,self%nccs
            diam      = diams(icc) + EROSION
            keep(icc) = diam >= diam_range(1) .and. diam <= diam_range(2)
        enddo
        deallocate(self%centres, self%diams)
        allocate(self%centres(2,count(keep)), self%diams(count(keep)))
        ipick = 0
        do icc = 1,self%nccs
            if( .not. keep(icc) ) cycle
            ipick = ipick + 1
            self%diams(ipick)     = diams(icc)
            self%centres(:,ipick) = nint(masscens(:,icc)/scale) + self%ldim_raw(1:2)/2 ! base 0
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
        get_nboxes = size(self%diams)
    end function get_nboxes

    ! the centres of the last pick's picks (pixels of the micrograph, base 0)
    function get_centres( self ) result( centres )
        class(picksegdiam), intent(in) :: self
        integer, allocatable :: centres(:,:)
        centres = self%centres
    end function get_centres

    ! the diameters of the last pick's picks, as measured: the erosion not added back (A)
    function get_diameters( self ) result( diams )
        class(picksegdiam), intent(in) :: self
        real, allocatable :: diams(:)
        diams = self%diams
    end function get_diameters

    ! the last pick's picks to the diameters' file fname, boxes of BOX_EXP_FAC times the largest diameter; nptcls the
    ! picks, boxes the file's lines, x y box box a column; no picks, no file
    subroutine write_pos_and_diams( self, fname, nptcls, boxes )
        class(picksegdiam),             intent(in)  :: self
        class(string),                  intent(in)  :: fname
        integer,                        intent(out) :: nptcls
        integer, allocatable, optional, intent(out) :: boxes(:,:)
        integer :: box, i
        nptcls = size(self%diams)
        if( present(boxes) ) allocate(boxes(4,nptcls))
        if( nptcls == 0 ) return
        box = round2even(BOX_EXP_FAC*self%moldiam_max/self%smpd_raw)
        call write_diams_file(fname, self%centres, self%diams, box)
        if( present(boxes) )then
            do i = 1,nptcls
                boxes(:,i) = [self%centres(:,i) - box/2, box, box]
            enddo
        endif
    end subroutine write_pos_and_diams

    ! The SEGPICK record of the last pick, made on mic: the micrograph, its sizes, carbon, components and picks, and
    ! the wall seconds by step, the micrograph's first
    subroutine write_bench( self, mic, part, numlen )
        use simple_bench_io,     only: open_bench_report, write_process_bench_context, write_bench_total,&
            &write_bench_lifetimes
        use simple_imgarr_utils, only: image_bytes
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
        ! the micrograph's spectrum, the images, the flags and the cascade last the geometry; the components a pick
        call write_bench_lifetimes(fnr, PREFIX, self%ngeom_builds, self%nmics, [0_int64, mic%bytes() +&
            &image_bytes(self%mic_shrink) + image_bytes(self%mic_den) + image_bytes(self%mic_bin) + carbon_free_bytes() +&
            &self%carbon%bytes() + self%cascade%bytes(), self%mic_bytes])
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

    contains

        integer(int64) function carbon_free_bytes()
            carbon_free_bytes = 0_int64
            if( allocated(self%carbon_free) ) carbon_free_bytes = storage_size(self%carbon_free, int64) / 8 *&
                &size(self%carbon_free, kind=int64)
        end function carbon_free_bytes

    end subroutine write_bench

    subroutine kill( self )
        class(picksegdiam), intent(inout) :: self
        if( allocated(self%centres)     ) deallocate(self%centres)
        if( allocated(self%diams)       ) deallocate(self%diams)
        if( allocated(self%carbon_free) ) deallocate(self%carbon_free)
        call self%micname%kill
        call self%mic_shrink%kill
        call self%mic_den%kill
        call self%mic_bin%kill_bimg
        call self%carbon%kill
        call self%cascade%kill
        self%moldiam_max  = 0.
        self%ldim_raw     = 0
        self%smpd_raw     = 0.
        self%ldim         = 0
        self%nccs         = 0
        self%carbon_pct   = 0.
        self%rt_steps     = 0._dp
        self%rt_tot       = 0._dp
        self%ngeom_builds = 0
        self%nmics        = 0
        self%mic_bytes    = 0_int64
        self%exists       = .false.
    end subroutine kill

    ! THE DIAMETERS' FILE

    ! picks to the diameters' file fname, a line each: x y box box diameter, x y the corner of the box around the
    ! centre (pixels of the micrograph, base 0), the diameter as measured (A); the file is made also without a pick
    subroutine write_diams_file( fname, centres, diams, box )
        class(string), intent(in) :: fname
        integer,       intent(in) :: centres(:,:) ! (2, picks)
        real,          intent(in) :: diams(:)
        integer,       intent(in) :: box
        integer :: funit, iostat, i
        call fopen(funit, status='REPLACE', action='WRITE', file=fname, iostat=iostat)
        if( iostat /= 0 ) THROW_HARD('failed opening '//fname%to_char()//'; write_diams_file')
        do i = 1,size(diams)
            write(funit,DIAMS_FMT) centres(:,i) - box/2, box, box, diams(i)
        enddo
        call fclose(funit)
    end subroutine write_diams_file

    ! the picks of the diameters' file fname: their centres (pixels of the micrograph, base 0) and diameters (A); none
    ! from a file of fewer than five columns
    subroutine read_diams_file( fname, centres, diams )
        use simple_nrtxtfile, only: nrtxtfile
        class(string),        intent(in)  :: fname
        integer, allocatable, intent(out) :: centres(:,:) ! (2, picks)
        real,    allocatable, intent(out) :: diams(:)
        type(nrtxtfile) :: diams_file
        real, allocatable :: line(:)
        integer :: nlines, i, box
        call diams_file%new(fname, 1)
        nlines = diams_file%get_ndatalines()
        if( diams_file%get_nrecs_per_line() < 5 ) nlines = 0
        allocate(centres(2,nlines), diams(nlines), line(max(5, diams_file%get_nrecs_per_line())))
        do i = 1,nlines
            call diams_file%readNextDataLine(line)
            box          = nint(line(3))
            centres(:,i) = nint(line(1:2)) + box/2
            diams(i)     = line(5)
        enddo
        call diams_file%kill
    end subroutine read_diams_file

    ! diameters as the diameters' file holds them, to its 0.1 A
    function diams_as_written( diams ) result( written )
        real, intent(in) :: diams(:)
        real, allocatable :: written(:)
        character(len=8) :: txt
        integer          :: i
        allocate(written(size(diams)))
        do i = 1,size(diams)
            write(txt,'(F8.1)') diams(i)
            read(txt,*) written(i)
        enddo
    end function diams_as_written

end module simple_picksegdiam
