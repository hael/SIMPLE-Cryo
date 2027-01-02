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
use simple_image,       only: image
use simple_micproc,     only: read_mic
use simple_sp_project,  only: sp_project
use simple_picksegdiam, only: picksegdiam, write_diams_file, read_diams_file, diams_as_written
use simple_gui_utils,   only: mic2thumb
implicit none

public :: segdiam_bin_picker, MOLDIAMS_PICK, prepicked, take_prepicks
private
#include "simple_local_flags.inc"

real,    parameter :: MOLDIAMS_PICK(6) = [20., 100., 200., 300., 400., 500.] ! diameter bin edges (A), also picksegdiam's diameters
integer, parameter :: NBINS            = size(MOLDIAMS_PICK) - 1
real,    parameter :: SMPD_SHRINK1     = 4.0  ! sampling of the segmentation; its 2x erosion is added back to the diameters
real,    parameter :: SIGMA_CRIT       = 3.   ! accepted-bin threshold on the absolute robust z-score of the bin mean
real,    parameter :: BOXFAC_MAX       = 1.5  ! box expansion factor at very small diameters
real,    parameter :: BOXFAC_MIN       = 1.0  ! floor expansion factor
real,    parameter :: BOXFAC_DECAY_PX  = 400. ! the factor reaches BOXFAC_MIN at this diameter in pixels

type :: segdiam_bin_picker
    private
    logical :: accepted_bins(NBINS) = .false.
    integer :: box                  = 0  ! box size (px) written to the box files
    real    :: mskdiam              = 0. ! mask diameter (A) for that box; 0 when the box was supplied
    logical :: l_bins_set           = .false.
  contains
    procedure :: new
    procedure :: pick
    procedure :: bins_set
    procedure :: get_accepted_bins
    procedure :: get_box
    procedure :: get_mskdiam
    procedure :: kill
end type segdiam_bin_picker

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
        use simple_pick_mic, only: pick_mic
        class(segdiam_bin_picker), intent(inout) :: self
        class(sp_project),         intent(inout) :: spproj
        character(len=*),          intent(in)    :: pcontrast
        integer,                   intent(in)    :: mic_to
        type(string), allocatable :: micnames(:), mic_den_names(:), thumb_names(:)
        integer,      allocatable :: orimap(:), bin_pops(:), cluster_for_bin(:), centres(:,:), mic_centres(:,:), first(:)
        real,         allocatable :: diams_arr(:), tmp(:), abs_z_scores(:), diams_boxes(:), mic_diams(:)
        real,         allocatable :: bin_means(:), bin_dsum(:), bin_dmin(:), bin_dmax(:)
        logical,      allocatable :: has_picks(:), accepted(:)
        type(string)       :: fbody_here, ext, boxfile
        type(pick_mic)     :: mic
        type(picksegdiam)  :: picker
        type(image)        :: mic_den
        type(stats_struct) :: diam_stats
        integer            :: nmics, imic, nptcls, i, n_accepted, i_acc, box_loc, ibin, box_single, outcome, ipick
        real               :: mad, smpd, diam_lo, diam_hi, diam_here, msk_single, diam_pix, boxfac_eff
        ! project metadata and the micrograph range
        smpd = spproj%get_smpd()
        call spproj%get_mics_table(micnames, orimap)
        nmics = mic_to
        if( nmics > size(micnames) )then
            THROW_WARN('mic_to out of range, setting current mic_to='//int2str(nmics)//', to nmics='//int2str(size(micnames)))
            nmics = size(micnames)
        endif
        diam_lo = MOLDIAMS_PICK(1)
        diam_hi = MOLDIAMS_PICK(size(MOLDIAMS_PICK))
        allocate(mic_den_names(nmics), thumb_names(nmics), first(nmics+1), has_picks(nmics))
        ! pass 1: the picks of every micrograph, the preprocessing's when it picked it, else picked here; the diameters
        ! for the bins (the preprocessing's to the 0.1 A of its file, the picker's as measured), the picks held for pass 2
        ! with their diameters to the 0.1 A of the diameters' file, whatever their source
        allocate(centres(2,0), diams_boxes(0), diams_arr(0))
        call picker%new(maxval(MOLDIAMS_PICK))
        call mic%new(pcontrast, backgr=.true.)
        do imic = 1, nmics
            fbody_here        = basename(micnames(imic))
            ext               = fname2ext(fbody_here)
            fbody_here        = get_fbody(fbody_here, ext)
            thumb_names(imic) = fbody_here%to_char()//DEN_SUFFIX//JPG_EXT
            first(imic)       = size(diams_boxes) + 1
            if( prepicked(spproj, orimap(imic)) )then
                has_picks(imic) = spproj%os_mic%isthere(orimap(imic), 'mic_diam')
                if( has_picks(imic) ) has_picks(imic) = file_exists(spproj%os_mic%get_str(orimap(imic), 'mic_diam'))
                call take_prepicks(spproj, orimap(imic), mic_centres, mic_diams, mic_den_names(imic))
                diams_arr   = [diams_arr, mic_diams]
                diams_boxes = [diams_boxes, mic_diams]
            else
                mic_den_names(imic) = ''
                call mic%load(micnames(imic), smpd)
                call picker%pick(mic, outcome, thumbfname=thumb_names(imic))
                mic_centres     = picker%get_centres()
                mic_diams       = picker%get_diameters()
                has_picks(imic) = size(mic_diams) > 0
                diams_arr       = [diams_arr, mic_diams]
                diams_boxes     = [diams_boxes, diams_as_written(mic_diams)]
            endif
            centres = reshape([centres, mic_centres], [2, size(centres,2) + size(mic_centres,2)])
        end do
        first(nmics+1) = size(diams_boxes) + 1
        call picker%kill
        call mic%kill
        if( size(diams_arr) == 0 ) THROW_HARD('No particle diameters collected across all micrographs')
        ! global diameter statistics, within the outer bin edges
        diams_arr = diams_arr + 2. * SMPD_SHRINK1 ! because of the 2X erosion in binarization
        tmp = pack(diams_arr, mask=diams_arr >= diam_lo .and. diams_arr <= diam_hi)
        call move_alloc(tmp, diams_arr)
        if( .not. allocated(diams_arr) .or. size(diams_arr) == 0 ) THROW_HARD('No particle diameters within strict boundary bins')
        call calc_stats(diams_arr, diam_stats)
        call print_diam_stats('CC diameter (in Angs) statistics', diam_stats%avg, diam_stats%minv, diam_stats%maxv,&
            &med=diam_stats%med, sde=diam_stats%sdev)
        ! bin populations, means and ranges
        allocate(bin_means(NBINS), bin_dsum(NBINS), source=0.)
        allocate(bin_pops(NBINS), source=0)
        allocate(bin_dmin(NBINS), source=huge(1.))
        allocate(bin_dmax(NBINS), source=0.)
        do i = 1, size(diams_arr)
            ibin = bin_index_from_bounds(diams_arr(i), MOLDIAMS_PICK, NBINS)
            bin_pops(ibin) = bin_pops(ibin) + 1
            bin_dsum(ibin) = bin_dsum(ibin) + diams_arr(i)
            if( diams_arr(i) < bin_dmin(ibin) ) bin_dmin(ibin) = diams_arr(i)
            if( diams_arr(i) > bin_dmax(ibin) ) bin_dmax(ibin) = diams_arr(i)
        enddo
        do i = 1, NBINS
            if( bin_pops(i) > 0 )then
                bin_means(i) = bin_dsum(i) / real(bin_pops(i))
            else
                bin_means(i) = 0.5 * (MOLDIAMS_PICK(i) + MOLDIAMS_PICK(i + 1)) ! midpoint keeps reporting defined
            endif
        end do
        ! accepted bins: decided by this batch the first time, then reused
        if( self%l_bins_set )then
            n_accepted = count(self%accepted_bins .and. (bin_pops > 0))
            write(logfhandle, *) ">>> N CLUSTERS ACCEPTED (CALLER-SUPPLIED): "//int2str(n_accepted)//" OUT OF "//int2str(NBINS)
        else
            mad = mad_gau(diams_arr, diam_stats%med)
            if( mad > 0. )then
                allocate(abs_z_scores(NBINS), source=abs((bin_means - diam_stats%med) / mad))
            else
                allocate(abs_z_scores(NBINS), source=0.) ! all diameters identical
            endif
            self%accepted_bins = (abs_z_scores < SIGMA_CRIT) .and. (bin_pops > 0)
            self%l_bins_set    = .true.
            n_accepted         = count(self%accepted_bins)
            write(logfhandle, *) ">>> N CLUSTERS ACCEPTED BY Z-SCORE THRESHOLDING: "//int2str(n_accepted)//" OUT OF "//int2str(NBINS)
        endif
        if( n_accepted == 0 )then
            THROW_WARN('No accepted cluster of diameters has any population; returning empty cluster set')
            call spproj%write_segment_inside('mic')
            return
        endif
        ! one box for every accepted bin: decided with the bins, then reused
        allocate(cluster_for_bin(NBINS), source=0)
        box_single = self%box
        i_acc      = 0
        do i = 1, NBINS
            if( bin_pops(i) > 0 .and. self%accepted_bins(i) ) then
                i_acc              = i_acc + 1
                cluster_for_bin(i) = i_acc
                if( self%box > 0 ) cycle
                diam_pix   = bin_dmax(i) / smpd
                boxfac_eff = BOXFAC_MIN + (BOXFAC_MAX - BOXFAC_MIN) * max(0., min(1., (BOXFAC_DECAY_PX - diam_pix) / BOXFAC_DECAY_PX))
                box_loc    = find_magic_box(max(2, nint(boxfac_eff * diam_pix)))
                box_single = max(box_single, box_loc)
            endif
        end do
        msk_single = (real(box_single) - COSMSKHALFWIDTH) * smpd
        ! pass 2: one box file per micrograph with picks, of those of them in an accepted bin, on the common box
        do imic = 1, nmics
            boxfile = basename(fname_new_ext(micnames(imic),'box'))
            nptcls = 0
            ! denoised thumbnail: the micrographs picked here made theirs
            if( file_exists(mic_den_names(imic)) )then ! the preprocessing's denoised micrograph
                call read_mic(mic_den_names(imic), mic_den)
                call mic2thumb(mic_den, thumb_names(imic), l_neg=.true.) ! particles black
            endif
            if( file_exists(thumb_names(imic)) )then
                call spproj%os_mic%set(orimap(imic), 'thumb_den', simple_abspath(thumb_names(imic)))
            endif
            if( has_picks(imic) )then
                write(logfhandle, *) ">>> PICKS TO CLUSTER BOXES: "//micnames(imic)%to_char()
                mic_diams = diams_boxes(first(imic):first(imic+1)-1)
                allocate(accepted(size(mic_diams)), source=.false.)
                do ipick = 1,size(mic_diams)
                    diam_here = mic_diams(ipick) + 2. * SMPD_SHRINK1 ! the 2X erosion in binarization, as in the bin decision
                    if( diam_here < diam_lo .or. diam_here > diam_hi ) cycle
                    ibin  = bin_index_from_bounds(diam_here, MOLDIAMS_PICK, NBINS)
                    i_acc = cluster_for_bin(ibin)
                    accepted(ipick) = i_acc > 0
                enddo
                nptcls      = count(accepted)
                mic_centres = centres(:,first(imic):first(imic+1)-1)
                call write_diams_file(boxfile, reshape(pack(mic_centres, spread(accepted, 1, 2)), [2, nptcls]),&
                    &pack(mic_diams, accepted), box_single)
                deallocate(accepted)
            endif
            if( nptcls > 0 )then
                call spproj%set_boxfile(orimap(imic), simple_abspath(boxfile), nptcls=nptcls)
            else
                call spproj%set_boxfile(orimap(imic), boxfile, nptcls=0)
            endif
        end do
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
        if( self%box == 0 )then
            self%box     = box_single
            self%mskdiam = msk_single
        endif
        call mic_den%kill
    end subroutine pick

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
        self%accepted_bins = .false.
        self%box           = 0
        self%mskdiam       = 0.
        self%l_bins_set    = .false.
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
    integer function bin_index_from_bounds( val, bounds, nbin ) result( ib )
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
