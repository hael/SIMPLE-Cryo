!@descr: segmentation-based picking of micrograph batches with one diameter-bin selection and box size for all batches
!==============================================================================
! MODULE: simple_segdiam_bin_picker
!
! PURPOSE:
!   Picks a batch of micrographs with picksegdiam (or takes the picks the
!   preprocessing handed on), sorts the particle diameters into the bins bounded
!   by MOLDIAMS_PICK, and writes one box file per micrograph with a single box
!   size. The first batch decides which bins are accepted (bins whose mean
!   diameter lies within SIGMA_CRIT robust z-scores of the batch median) and
!   the box size; later batches reuse both, so every batch of a stream is
!   picked alike. The decision can also be supplied to new().
!
! LIFECYCLE:
!   new([accepted_bins, box]) -> { pick(spproj, ...) } -> kill()
!==============================================================================
module simple_segdiam_bin_picker
use simple_core_module_api
use simple_image,       only: image, window_inside
use simple_micproc,     only: read_mic
use simple_sp_project,  only: sp_project
use simple_picksegdiam, only: picksegdiam, write_diams_file, read_diams_file, diams_as_written
use simple_gui_utils,   only: mic2thumb
implicit none

public :: segdiam_bin_picker, MOLDIAMS_PICK, prepicked, take_prepicks
public :: run_opening_picker_tests
private
#include "simple_local_flags.inc"

real,    parameter :: MOLDIAMS_PICK(6) = [20., 100., 200., 300., 400., 500.] ! diameter bin edges (A), also picksegdiam's diameters
integer, parameter :: NBINS            = size(MOLDIAMS_PICK) - 1
real,    parameter :: SMPD_SHRINK1     = 4.0  ! sampling of the segmentation; its 2x erosion is added back to the diameters
real,    parameter :: SIGMA_CRIT       = 3.   ! accepted-bin threshold on the absolute robust z-score of the bin mean
real,    parameter :: BOXFAC_MAX       = 1.5  ! box expansion factor at very small diameters
real,    parameter :: BOXFAC_MIN       = 1.0  ! floor expansion factor
real,    parameter :: BOXFAC_DECAY_PX  = 400. ! the factor reaches BOXFAC_MIN at this diameter in pixels

! A centre already accounts for the original window. Keep both diameter precisions.
type :: mic_picks
    type(string)         :: name, den, thumb
    integer              :: row, dims(3) = 0
    integer, allocatable :: centres(:,:)
    real,    allocatable :: measured(:), written(:)
    logical              :: has_picks
end type mic_picks

type :: segdiam_bin_picker
    private
    type(mic_picks), allocatable :: records(:)
    type(stats_struct)           :: stats
    real                         :: spread = 0., smpd = 0.
    real,            allocatable :: pool(:)
    logical                      :: accepted_bins(NBINS)  = .false.
    logical                      :: populated_bins(NBINS) = .false.
    integer                      :: box                   = 0  ! box size (px) written to the box files
    real                         :: mskdiam               = 0. ! mask diameter (A) for that box; 0 when the box was supplied
    logical                      :: l_bins_set            = .false.
  contains
    procedure :: new
    procedure :: pick
    procedure :: gather
    procedure :: decide
    procedure, private :: pool_diameters
    procedure :: write_boxes
    procedure :: count_mics
    procedure :: expected
    procedure :: windows
    procedure :: bins_set
    procedure :: get_accepted_bins
    procedure :: get_box
    procedure :: get_mskdiam
    procedure :: kill
end type segdiam_bin_picker

interface
    module subroutine run_opening_picker_tests()
    end subroutine run_opening_picker_tests
end interface

contains

    ! Without arguments the first pick() decides the accepted bins and the box size; with
    ! accepted_bins (one per bin of MOLDIAMS_PICK) and `box` every pick() uses those.
    subroutine new( self, accepted_bins, box )
        class(segdiam_bin_picker), intent(inout) :: self
        logical, optional,         intent(in)    :: accepted_bins(:)
        integer, optional,         intent(in)    :: box
        call self%kill()
        if( present(accepted_bins) .neqv. present(box) ) THROW_HARD('accepted_bins and box are supplied together; new')
        if( .not. present(accepted_bins) ) return
        if( size(accepted_bins) /= NBINS ) THROW_HARD('size(accepted_bins) must equal size(MOLDIAMS_PICK)-1; new')
        self%accepted_bins = accepted_bins
        self%box           = box
        self%l_bins_set    = .true.
    end subroutine new

    ! Picks the first mic_to micrographs of spproj and writes their box files; micrographs
    ! left without particles or box file are removed from the project, which is written.
    subroutine pick( self, spproj, pcontrast, mic_to )
        class(segdiam_bin_picker), intent(inout) :: self
        class(sp_project),         intent(inout) :: spproj
        character(len=*),          intent(in)    :: pcontrast
        integer,                   intent(in)    :: mic_to
        integer :: n, populated
        logical :: supplied
        supplied = self%l_bins_set
        if( allocated(self%records) ) deallocate(self%records)
        call self%gather(spproj, pcontrast, mic_to, legacy=.true.)
        if( sum([(size(self%records(n)%measured), n=1,size(self%records))]) == 0 )then
            THROW_HARD('No particle diameters collected across all micrographs')
        endif
        if( size(self%pool) == 0 ) THROW_HARD('No particle diameters within strict boundary bins')
        call print_diam_stats('CC diameter (in Angs) statistics', self%stats%avg, self%stats%minv, self%stats%maxv,&
            &med=self%stats%med, sde=self%stats%sdev)
        call self%decide(n, populated)
        if( supplied )then
            write(logfhandle, *) ">>> N CLUSTERS ACCEPTED (CALLER-SUPPLIED): "//int2str(populated)//" OUT OF "//int2str(NBINS)
        else
            write(logfhandle, *) ">>> N CLUSTERS ACCEPTED BY Z-SCORE THRESHOLDING: "//int2str(populated)//" OUT OF "//int2str(NBINS)
        endif
        self%l_bins_set = .true.
        if( populated == 0 )then
            THROW_WARN('No accepted cluster of diameters has any population; returning empty cluster set')
            call spproj%write_segment_inside('mic')
            return
        endif
        call self%write_boxes(spproj, 1)
        deallocate(self%records, self%pool)
    end subroutine pick

    integer function count_mics( self )
        class(segdiam_bin_picker), intent(in) :: self
        count_mics = 0
        if( allocated(self%records) ) count_mics = size(self%records)
    end function count_mics

    ! Append one admitted set. Only the original caller accepts an unchecked hand-off.
    subroutine gather( self, spproj, pcontrast, mic_to, legacy, error )
        use simple_pick_mic, only: pick_mic
        class(segdiam_bin_picker), intent(inout) :: self
        class(sp_project),         intent(inout) :: spproj
        character(len=*),          intent(in)    :: pcontrast
        integer,                   intent(in)    :: mic_to
        logical,      optional,    intent(in)    :: legacy
        type(string), optional,    intent(out)   :: error
        type(string),    allocatable :: micnames(:)
        integer,         allocatable :: orimap(:)
        type(mic_picks), allocatable :: more(:)
        type(pick_mic)    :: mic
        type(picksegdiam) :: picker
        type(string)      :: body, path
        integer           :: i, n, prev, row, outcome, nimg, expected_count
        logical           :: check
        check = .true.
        if( present(legacy) ) check = .not. legacy
        if( present(error) ) error = ''
        call spproj%get_mics_table(micnames, orimap)
        n = 0
        if( allocated(micnames) ) n = min(mic_to, size(micnames))
        if( n < mic_to )then
            THROW_WARN('mic_to out of range, setting current mic_to='//int2str(mic_to)//', to nmics='//int2str(n))
        endif
        prev = self%count_mics()
        allocate(more(prev+n))
        if( prev > 0 ) more(1:prev) = self%records
        call move_alloc(more,self%records)
        if( n > 0 .and. prev == 0 ) self%smpd = spproj%get_smpd()
        call picker%new(maxval(MOLDIAMS_PICK))
        call mic%new(pcontrast, backgr=.true.)
        do i=1,n
            associate(r => self%records(prev+i))
                row = orimap(i)
                r%row = row
                r%name = micnames(i)
                body = basename(r%name)
                r%thumb = get_fbody(body,fname2ext(body))//DEN_SUFFIX//JPG_EXT
                if( check )then
                    if( .not. file_exists(r%name) )then
                        if( present(error) ) error = 'Missing micrograph '//r%name%to_char()
                        exit
                    endif
                    call find_ldim_nptcls(r%name,r%dims,nimg)
                endif
                if( prepicked(spproj,row) )then
                    expected_count = -1
                    if( spproj%os_mic%isthere(row,'mic_ndiam') ) expected_count = spproj%os_mic%get_int(row,'mic_ndiam')
                    r%has_picks = spproj%os_mic%isthere(row,'mic_diam')
                    if( r%has_picks )then
                        path = spproj%os_mic%get_str(row,'mic_diam')
                        r%has_picks = file_exists(path)
                    endif
                    if( check )then
                        if( .not. r%has_picks .and. expected_count > 0 )then
                            if( present(error) ) error = 'Missing diameter file for '//r%name%to_char()
                            exit
                        endif
                        if( r%has_picks )then
                            if( .not. valid_diameters(path, expected_count) )then
                                if( present(error) ) error = 'Malformed diameter file '//path%to_char()
                                exit
                            endif
                        endif
                    endif
                    call take_prepicks(spproj,row,r%centres,r%measured,r%den)
                    r%written = r%measured
                else
                    r%den = ''
                    call mic%load(r%name,self%smpd)
                    call picker%pick(mic,outcome,thumbfname=r%thumb)
                    r%centres = picker%get_centres()
                    r%measured = picker%get_diameters()
                    r%has_picks = size(r%measured) > 0
                    r%written = diams_as_written(r%measured)
                    if( check ) write(logfhandle,'(A,I0,1X,A)') '>>> SEGMENTED LOCALLY ',size(r%written),r%name%to_char()
                endif
            end associate
        enddo
        call picker%kill
        call mic%kill
        if( i <= n ) return
        call self%pool_diameters()
    end subroutine gather

    ! Guard the numeric table reader against ragged or truncated hand-offs.
    logical function valid_diameters( path, expected_count )
        use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
        class(string), intent(in) :: path
        integer,       intent(in) :: expected_count
        integer            :: ios, unit, n
        character(len=512) :: line
        real               :: values(5)
        valid_diameters = .false.
        open(newunit=unit,file=path%to_char(),status='old',action='read',iostat=ios)
        if( ios /= 0 ) return
        n = 0
        do
            read(unit,'(A)',iostat=ios) line
            if( ios /= 0 ) exit
            values = 0.
            read(line,*,iostat=ios) values
            if( ios /= 0 )then
                ios = 1
                exit
            endif
            if( .not. all(ieee_is_finite(values)) .or. minval(values(3:)) <= 0. ) exit
            n = n+1
        enddo
        close(unit)
        valid_diameters = is_iostat_end(ios) .and. (expected_count < 0 .or. expected_count == n)
    end function valid_diameters

    ! Prepare the pooled statistics with the same estimators as a single batch.
    subroutine pool_diameters( self )
        class(segdiam_bin_picker), intent(inout) :: self
        real, allocatable :: diam(:)
        integer :: i
        diam = [(self%records(i)%measured, i=1,size(self%records))] + 2.*SMPD_SHRINK1
        self%pool = pack(diam,diam >= MOLDIAMS_PICK(1) .and. diam <= MOLDIAMS_PICK(NBINS+1))
        if( size(self%pool) == 0 ) return
        if( size(self%pool) == 1 )then
            self%stats%avg = self%pool(1)
            self%stats%minv = self%pool(1)
            self%stats%maxv = self%pool(1)
            self%stats%med = self%pool(1)
            self%stats%sdev = 0.
        else
            call calc_stats(self%pool,self%stats)
        endif
        self%spread = mad_gau(self%pool,self%stats%med)
    end subroutine pool_diameters

    ! A tentative decision never supplies the next decision's bins or box.
    pure subroutine decide( self, n, populated )
        class(segdiam_bin_picker), intent(inout) :: self
        integer,                   intent(out)   :: n
        integer, optional,         intent(out)   :: populated
        integer, allocatable :: bin_pops(:)
        real,    allocatable :: bin_means(:), bin_dsum(:), bin_dmax(:)
        logical :: bins(NBINS)
        integer :: i, ibin, box_single, box_loc
        real    :: diam_pix, boxfac_eff
        n = 0
        self%populated_bins = .false.
        if( present(populated) ) populated = 0
        if( .not. self%l_bins_set )then
            self%box = 0
            self%mskdiam = 0.
            self%accepted_bins = .false.
        endif
        if( .not. allocated(self%pool) ) return
        if( size(self%pool) == 0 ) return
        ! bin populations, means and ranges
        allocate(bin_means(NBINS), bin_dsum(NBINS), source=0.)
        allocate(bin_pops(NBINS), source=0)
        allocate(bin_dmax(NBINS), source=0.)
        do i = 1, size(self%pool)
            ibin = bin_index_from_bounds(self%pool(i), MOLDIAMS_PICK, NBINS)
            bin_pops(ibin) = bin_pops(ibin) + 1
            bin_dsum(ibin) = bin_dsum(ibin) + self%pool(i)
            if( self%pool(i) > bin_dmax(ibin) ) bin_dmax(ibin) = self%pool(i)
        enddo
        do i = 1, NBINS
            if( bin_pops(i) > 0 )then
                bin_means(i) = bin_dsum(i) / real(bin_pops(i))
            else
                bin_means(i) = 0.5 * (MOLDIAMS_PICK(i) + MOLDIAMS_PICK(i + 1)) ! midpoint keeps reporting defined
            endif
        end do
        bins = bin_pops > 0
        if( self%l_bins_set )then
            bins = bins .and. self%accepted_bins
        else
            if( self%spread > 0. ) bins = bins .and. abs((bin_means-self%stats%med)/self%spread) < SIGMA_CRIT
            self%accepted_bins = bins
        endif
        self%populated_bins = bins
        if( present(populated) ) populated = count(bins)
        if( .not. any(bins) ) return
        box_single = self%box
        do i = 1, NBINS
            if( bin_pops(i) > 0 .and. bins(i) ) then
                if( self%box > 0 ) cycle
                diam_pix   = bin_dmax(i) / self%smpd
                boxfac_eff = BOXFAC_MIN + (BOXFAC_MAX - BOXFAC_MIN) * max(0., min(1., (BOXFAC_DECAY_PX - diam_pix) / BOXFAC_DECAY_PX))
                box_loc    = find_magic_box(max(2, nint(boxfac_eff * diam_pix)))
                box_single = max(box_single, box_loc)
            endif
        end do
        if( self%box == 0 )then
            self%box = box_single
            self%mskdiam = (real(box_single)-COSMSKHALFWIDTH)*self%smpd
        endif
        do i=1,size(self%records)
            n = n + self%expected(i)
        enddo
    end subroutine decide

    pure elemental logical function accepted_pick( diam, self )
        real,                      intent(in) :: diam
        class(segdiam_bin_picker), intent(in) :: self
        real :: d
        d = diam + 2.*SMPD_SHRINK1
        accepted_pick = .false.
        if( d < MOLDIAMS_PICK(1) .or. d > MOLDIAMS_PICK(NBINS+1) ) return
        accepted_pick = self%populated_bins(bin_index_from_bounds(d,MOLDIAMS_PICK,NBINS))
    end function accepted_pick

    pure integer function expected( self, i ) result( n )
        class(segdiam_bin_picker), intent(in) :: self
        integer,                   intent(in) :: i
        integer :: j
        n = 0
        associate(r => self%records(i))
            do j=1,size(r%written)
                if( extractable(self,r,j) ) n = n+1
            enddo
        end associate
    end function expected

    pure logical function extractable( self, r, j )
        class(segdiam_bin_picker), intent(in) :: self
        type(mic_picks),           intent(in) :: r
        integer,                   intent(in) :: j
        extractable = accepted_pick(r%written(j),self)
        if( extractable ) extractable = window_inside(r%dims,r%centres(:,j)-self%box/2,self%box)
    end function extractable

    subroutine windows( self, i, name, corners )
        class(segdiam_bin_picker), intent(in)  :: self
        integer,                   intent(in)  :: i
        type(string),              intent(out) :: name
        integer, allocatable,      intent(out) :: corners(:,:)
        integer :: j,k
        allocate(corners(2,self%expected(i)))
        k = 0
        associate(r => self%records(i))
            name = r%name
            do j=1,size(r%written)
                if( .not. extractable(self,r,j) ) cycle
                k = k+1
                corners(:,k) = r%centres(:,j)-self%box/2
            enddo
        end associate
    end subroutine windows

    subroutine write_boxes( self, spproj, first )
        class(segdiam_bin_picker), intent(in)    :: self
        class(sp_project),         intent(inout) :: spproj
        integer,                   intent(in)    :: first
        logical, allocatable :: accepted(:)
        type(string) :: boxfile
        type(image)  :: mic_den
        integer      :: i, nptcls
        do i=first,min(size(self%records),first+spproj%os_mic%get_noris()-1)
            associate(r => self%records(i))
                boxfile = basename(fname_new_ext(r%name,'box'))
                nptcls = 0
                if( file_exists(r%den) )then
                    call read_mic(r%den,mic_den)
                    call mic2thumb(mic_den,r%thumb,l_neg=.true.)
                endif
                if( file_exists(r%thumb) ) call spproj%os_mic%set(r%row,'thumb_den',simple_abspath(r%thumb))
                if( r%has_picks )then
                    write(logfhandle, *) ">>> PICKS TO CLUSTER BOXES: "//r%name%to_char()
                    accepted = accepted_pick(r%written,self)
                    nptcls = count(accepted)
                    call write_diams_file(boxfile,reshape(pack(r%centres,spread(accepted,1,2)),[2,nptcls]),&
                        &pack(r%written,accepted),self%box)
                endif
                if( .not. self%l_bins_set )then
                    if( self%expected(i) == 0 ) nptcls = 0
                endif
                if( nptcls > 0 )then
                    call spproj%set_boxfile(r%row,simple_abspath(boxfile),nptcls=nptcls)
                else
                    call spproj%set_boxfile(r%row,boxfile,nptcls=0)
                endif
            end associate
        enddo
        ! remove micrographs that are rejected, have no particles, or no readable box file
        do i = spproj%os_mic%get_noris(), 1, -1
            if( spproj%os_mic%get(i, 'state') < 1.0 )then
                call spproj%os_mic%delete(i)
                cycle
            endif
            if( .not. spproj%os_mic%isthere(i, 'nptcls') )then
                call spproj%os_mic%delete(i)
                cycle
            endif
            if( spproj%os_mic%get(i, 'nptcls') <= 0.0 )then
                call spproj%os_mic%delete(i)
                cycle
            endif
            if( .not. spproj%os_mic%isthere(i, 'boxfile') )then
                call spproj%os_mic%delete(i)
                cycle
            endif
            boxfile = spproj%os_mic%get_str(i, 'boxfile')
            if( boxfile%strlen() == 0 .or. .not. file_exists(boxfile) )then
                call boxfile%kill
                call spproj%os_mic%delete(i)
                cycle
            endif
            call boxfile%kill
        enddo
        call spproj%write_segment_inside('mic')
        call spproj%write()
        call mic_den%kill
    end subroutine write_boxes

    ! .true. once the accepted bins are known, decided by a pick() or supplied to new().
    logical function bins_set( self )
        class(segdiam_bin_picker), intent(in) :: self
        bins_set = self%l_bins_set
    end function bins_set

    function get_accepted_bins( self ) result( accepted_bins )
        class(segdiam_bin_picker), intent(in) :: self
        logical :: accepted_bins(NBINS)
        accepted_bins = self%accepted_bins
    end function get_accepted_bins

    ! The box size (px), 0 until a pick() has decided it.
    integer function get_box( self )
        class(segdiam_bin_picker), intent(in) :: self
        get_box = self%box
    end function get_box

    ! The mask diameter (A) for the decided box, 0 when the box was supplied.
    real function get_mskdiam( self )
        class(segdiam_bin_picker), intent(in) :: self
        get_mskdiam = self%mskdiam
    end function get_mskdiam

    subroutine kill( self )
        class(segdiam_bin_picker), intent(inout) :: self
        self%populated_bins = .false.
        self%accepted_bins = .false.
        self%box           = 0
        self%mskdiam       = 0.
        self%l_bins_set    = .false.
        if( allocated(self%records) ) deallocate(self%records)
        if( allocated(self%pool) ) deallocate(self%pool)
    end subroutine kill

    subroutine print_diam_stats( label, avgv, minv, maxv, med, sde )
        character(len=*), intent(in) :: label
        real,             intent(in) :: avgv, minv, maxv
        real, optional,   intent(in) :: med, sde
        print *, label
        print *, 'avg diam: ', avgv
        if( present(med) ) print *, 'med diam: ', med
        if( present(sde) ) print *, 'sde diam: ', sde
        print *, 'min diam: ', minv
        print *, 'max diam: ', maxv
    end subroutine print_diam_stats

    ! whether the preprocessing picked micrograph i of spproj: mic_ndiam in its row, or the names of its denoised and
    ! binary images in a row without mic_ndiam
    logical function prepicked( spproj, i )
        class(sp_project), intent(in) :: spproj
        integer,           intent(in) :: i
        prepicked = spproj%os_mic%isthere(i, 'mic_ndiam')
        if( .not. prepicked ) prepicked = spproj%os_mic%isthere(i, 'mic_den') .and. spproj%os_mic%isthere(i, 'mic_bin')
    end function prepicked

    ! the preprocessing's picks of micrograph i, taken out of its row: their centres and diameters from the diameters'
    ! file mic_diam names (none without it), and the name of the denoised micrograph ('' without one); the row loses
    ! the keys of the hand-off, mic_diam only when its file exists
    subroutine take_prepicks( spproj, i, centres, diams, den_name )
        class(sp_project),    intent(inout) :: spproj
        integer,              intent(in)    :: i
        integer, allocatable, intent(out)   :: centres(:,:) ! (2, picks): pixels of the micrograph, base 0
        real,    allocatable, intent(out)   :: diams(:)     ! (A), the erosion not added back
        type(string),         intent(out)   :: den_name
        character(len=9), parameter :: KEYS(3) = [character(len=9) :: 'mic_ndiam', 'mic_den', 'mic_bin']
        type(string) :: diams_name, intg
        integer      :: ikey
        allocate(centres(2,0), diams(0))
        den_name = spproj%os_mic%get_str(i, 'mic_den')
        if( spproj%os_mic%isthere(i, 'mic_diam') )then
            diams_name = spproj%os_mic%get_str(i, 'mic_diam')
            if( file_exists(diams_name) )then
                call read_diams_file(diams_name, centres, diams)
                call spproj%os_mic%delete_entry(i, 'mic_diam')
            endif
        endif
        intg = spproj%os_mic%get_str(i, 'intg')
        write(logfhandle, *) ">>> FOUND PICK-PREPROCESSING FOR MICROGRAPH "//intg%to_char()//". IMPORTED "//&
            &int2str(size(diams))//" DIAMETERS"
        do ikey = 1,size(KEYS)
            if( spproj%os_mic%isthere(i, trim(KEYS(ikey))) ) call spproj%os_mic%delete_entry(i, trim(KEYS(ikey)))
        enddo
    end subroutine take_prepicks

    ! binary search for the bin of val; intervals [b1,b2], (b2,b3], ..., (b_{N-1},bN]
    pure integer function bin_index_from_bounds( val, bounds, nbin ) result( ib )
        real,    intent(in) :: val
        real,    intent(in) :: bounds(:)
        integer, intent(in) :: nbin
        integer :: l, r, m
        l = 1
        r = nbin
        do while( l < r )
            m = (l + r) / 2
            if( val > bounds(m + 1) )then
                l = m + 1
            else
                r = m
            endif
        end do
        ib = l
    end function bin_index_from_bounds

end module simple_segdiam_bin_picker
