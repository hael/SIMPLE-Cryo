!@descr: extension of the image class to provide 2D/3D envelope and adaptive masking
module simple_image_msk
use simple_core_module_api
use simple_image,      only: image
use simple_image_bin,  only: image_bin
use simple_parameters, only: parameters
use simple_segmentation
implicit none

public :: image_msk, automask2D, automask2D_settings, automask2D_settings_from
public :: automask2D_mskdiam, density_inoutside_mask
public :: read_mskfile
private
#include "simple_local_flags.inc"

logical, parameter :: L_WRITE = .false.

! What 2D automasking reads: the low-pass limit (A) before binarisation, the layers grown, the
! median filter window (px), the soft edge (px), tight (positive) Otsu, the mask radius (px; 0:
! half the box less the soft edge), the cropped box with its mask radius (px) for images of that
! box, and whether this process writes masks when asked (the first part). automask2D_settings_from
! fills it from a parameters object.
type :: automask2D_settings
    real    :: amsklp   = 0.
    integer :: ngrow    = 0
    integer :: winsz    = 0
    integer :: edge     = 6
    logical :: l_tight  = .false.
    real    :: msk      = 0.
    integer :: box_crop = 0
    real    :: msk_crop = 0.
    logical :: l_writer = .true.
end type automask2D_settings

! 2D automasking with explicit settings, or from a parameters object with explicit ngrow, winsz
! and edge
interface automask2D
    module procedure automask2D_set
    module procedure automask2D_params
end interface automask2D

type, extends(image_bin) :: image_msk
    private
    real    :: amsklp    = 0. ! low-pass limit
    real    :: pix_thres = 0. ! binarisation threshold
    integer :: edge      = 6  ! edge width
    integer :: binwidth  = 1  ! additional layers to grow
  contains
    procedure          :: automask3D
    procedure          :: automask3D_field
    procedure          :: components_from_lmask
    procedure          :: soften
    procedure          :: take_softened
    procedure          :: apply_3Dmask
    procedure          :: estimate_spher_mask_diam
    procedure, private :: automask3D_binarize
end type image_msk

contains

    ! Conservative density envelope: low-pass at amsklp (or lp_override),
    ! Otsu (or explicit) binarization, largest connected component, optional hole filling,
    ! spherical dilation by binwidth layers, outward cosine skirt of edge voxels.
    subroutine automask3D( self, params, vol, l_tight, pix_thres, vol_masked, lp_override, l_report, &
        &binwidth_override, edge_override, core, dilated, l_fill_holes )
        class(image_msk),       intent(inout) :: self
        class(parameters),      intent(in)    :: params
        class(image),           intent(in)    :: vol
        logical,                intent(in)    :: l_tight
        real,         optional, intent(in)    :: pix_thres
        class(image), optional, intent(inout) :: vol_masked
        real,         optional, intent(in)    :: lp_override
        logical,      optional, intent(in)    :: l_report
        integer,      optional, intent(in)    :: binwidth_override, edge_override
        class(image), optional, intent(inout) :: core, dilated
        logical,      optional, intent(in)    :: l_fill_holes
        integer :: binwidth, edge
        call self%automask3D_field(params, vol, l_tight, binwidth, edge, pix_thres, lp_override, l_report, &
            &binwidth_override, edge_override)
        if( present(l_fill_holes) )then
            if( l_fill_holes ) call self%set_edgecc2background(all_boundaries=.true.)
        endif
        ! Morphological growth and soft edge
        if( present(core) ) call core%copy(self)
        call self%soften(.false., binwidth, edge, dilated)
        ! optionally mask
        if( present(vol_masked) )then
            call vol_masked%copy( vol )
            call self%apply_3Dmask( vol_masked )
        endif
    end subroutine automask3D

    ! automask3D's binary field before its growth and edge, with the layers to grow and the edge's voxels it
    ! leaves to the passes (soften, or a caller's own)
    subroutine automask3D_field( self, params, vol, l_tight, binwidth, edge, pix_thres, lp_override, l_report, &
        &binwidth_override, edge_override )
        class(image_msk),  intent(inout) :: self
        class(parameters), intent(in)    :: params
        class(image),      intent(in)    :: vol
        logical,           intent(in)    :: l_tight
        integer,           intent(out)   :: binwidth, edge
        real,    optional, intent(in)    :: pix_thres
        real,    optional, intent(in)    :: lp_override
        logical, optional, intent(in)    :: l_report
        integer, optional, intent(in)    :: binwidth_override, edge_override
        logical :: l_rep
        if( vol%is_2d() )THROW_HARD('automask3D is intended for volumes only')
        l_rep = .true.
        if( present(l_report) ) l_rep = l_report
        self%amsklp   = params%amsklp
        if( present(lp_override) ) self%amsklp = lp_override
        self%binwidth = params%binwidth
        self%edge     = params%edge
        if( present(binwidth_override) ) self%binwidth = binwidth_override
        if( present(edge_override) ) self%edge = edge_override
        binwidth = self%binwidth
        edge     = self%edge
        if( l_rep ) write(logfhandle,'(A,F7.2,A,I3,A,I3,A)') '>>> AUTOMASKING LOW-PASS/DILATION LAYERS/EDGE: ',&
            &self%amsklp, ' A/',self%binwidth, ' voxels/', self%edge, ' voxels'
        ! low-pass smoothing
        call self%new_bimg(vol%get_ldim(), vol%get_smpd())
        call self%copy(vol)
        call self%bp(0., self%amsklp)
        call self%ifft
        if( L_WRITE .and. params%part == 1 ) call self%write(string('automask_lowpass.mrc'))
        ! segmentation
        call self%automask3D_binarize(params, l_tight, pix_thres, l_report=l_rep)
    end subroutine automask3D_field

    ! The passes that turn a binary field into an envelope: its holes filled when asked (before the growth, so that
    ! interior voids close exactly instead of being bridged by the grown layers), spherical dilation by binwidth
    ! layers, an outward cosine skirt of edge voxels. dilated takes the grown field before its skirt
    subroutine soften( self, l_fill_holes, binwidth, edge, dilated )
        class(image_msk),       intent(inout) :: self
        logical,                intent(in)    :: l_fill_holes
        integer,                intent(in)    :: binwidth, edge
        class(image), optional, intent(inout) :: dilated
        if( l_fill_holes ) call self%set_edgecc2background
        call self%grow_bins(binwidth)
        if( present(dilated) ) call dilated%copy(self)
        call self%cos_edge(edge)
    end subroutine soften

    ! The mask as soften leaves it, from passes another made: the soft field, whose voxels at one are the grown
    ! binary field
    subroutine take_softened( self, soft )
        class(image_msk), intent(inout) :: self
        real,             intent(in)    :: soft(:,:,:)
        call self%set_imat(merge(1, 0, soft >= 1.))
        call self%set_rmat(soft, .false.)
    end subroutine take_softened

    subroutine apply_3Dmask( self, vol, usable )
        class(image_msk),  intent(in)    :: self
        class(image),      intent(inout) :: vol
        logical, optional, intent(out)   :: usable
        call vol%zero_env_background(self, usable)
        if( present(usable) )then
            if( .not. usable ) return
        endif
        call vol%mul(self)
    end subroutine apply_3Dmask

    ! diameter in A of the particle: the largest connected component of the volume low-pass filtered at amsklp
    ! and binarised by Otsu; the caller turns it into a mask radius
    subroutine estimate_spher_mask_diam( self, params, vol, amsklp, diam )
        class(image_msk),  intent(inout) :: self
        class(parameters), intent(in)    :: params
        class(image),      intent(inout) :: vol
        real,              intent(in)    :: amsklp
        real,              intent(out)   :: diam
        type(image) :: vol_filt
        if( vol%is_2d() )THROW_HARD('estimate_spher_mask_diam is intended for volumes only; automask3D')
        self%amsklp = amsklp
        ! filter 
        call vol_filt%copy(vol)
        call vol_filt%bp(0., self%amsklp)
        ! transfer image to binary image
        call self%transfer2bimg(vol_filt)
        ! binarization
        call self%automask3D_binarize(params, l_tight=.false.)
        ! diameter of the largest component, the only one left (label 1)
        call self%diameter_cc(1, diam)
        ! destruct
        call vol_filt%kill
    end subroutine estimate_spher_mask_diam

    ! The substantial connected components of the segmentation as a binary field, before any pass softens it; none
    ! kept (an empty field, or no component) leaves the mask unmade
    subroutine components_from_lmask( self, lmask, smpd, minvol_frac, n_ccs, n_ccs_kept )
        class(image_msk), intent(inout) :: self
        logical,          intent(in)    :: lmask(:,:,:)
        real,             intent(in)    :: smpd
        real,             intent(in)    :: minvol_frac
        integer,          intent(out)   :: n_ccs, n_ccs_kept
        integer, allocatable :: ccsizes(:), imat(:,:,:)
        type(image_bin) :: ccimage
        integer         :: ldim_l(3), minsz, icc, i, j, k
        ldim_l = shape(lmask)
        n_ccs      = 0
        n_ccs_kept = 0
        if( ldim_l(3) < 2 ) THROW_HARD('components_from_lmask is intended for volumes only')
        if( .not.any(lmask) )then
            THROW_WARN('empty binary field, no envelope produced; components_from_lmask')
            return
        endif
        call self%new_bimg(ldim_l, smpd)
        call self%set_imat(merge(1, 0, lmask))
        call self%find_ccs(ccimage)
        ccsizes = ccimage%size_ccs()
        n_ccs   = size(ccsizes)
        if( maxval(ccsizes) < 1 )then
            THROW_WARN('no connected components found; components_from_lmask')
            call ccimage%kill_bimg
            return
        endif
        minsz = 1
        if( minvol_frac > 0. ) minsz = max(1, nint(minvol_frac * real(maxval(ccsizes))))
        n_ccs_kept = count(ccsizes >= minsz)
        call ccimage%get_imat(imat)
        call ccimage%kill_bimg
        !$omp parallel do collapse(3) schedule(static) default(shared) private(i,j,k,icc) proc_bind(close)
        do k = 1, ldim_l(3)
            do j = 1, ldim_l(2)
                do i = 1, ldim_l(1)
                    icc = imat(i,j,k)
                    if( icc < 1 ) cycle
                    imat(i,j,k) = merge(1, 0, ccsizes(icc) >= minsz)
                end do
            end do
        end do
        !$omp end parallel do
        call self%set_imat(imat)
        deallocate(ccsizes, imat)
    end subroutine components_from_lmask

    subroutine automask3D_binarize( self, params, l_tight, pix_thres, l_report )
        class(image_msk),  intent(inout) :: self
        class(parameters), intent(in)    :: params
        logical,           intent(in)    :: l_tight
        real,    optional, intent(in)    :: pix_thres
        logical, optional, intent(in)    :: l_report
        integer, allocatable :: cc_sz(:)
        type(image_bin) :: vol_ccs
        integer         :: i
        logical         :: l_rep
        l_rep = .true.
        if( present(l_report) ) l_rep = l_report
        ! binarization
        if( present(pix_thres) )then
            call self%binarize(pix_thres)
        else
            call otsu_img(self, tight=l_tight)
        endif
        call self%set_imat
        if( L_WRITE .and. params%part == 1 ) call self%write(string('automask_binarized.mrc'))
        ! identify connected components
        call self%find_ccs(vol_ccs, update_imat=.true.)
        cc_sz = vol_ccs%size_ccs()
        if( l_rep ) write(logfhandle,'(A,I7,A)'  ) '>>> FOUND: ', size(cc_sz), ' CONNECTED COMPONENT(S)'
        ! extract largest CC
        i = maxloc(cc_sz, dim=1)
        call vol_ccs%cc2bin(i)
        call self%copy_bimg(vol_ccs)
        if( L_WRITE .and. params%part == 1 ) call self%write(string('automask_cc.mrc'))
        call vol_ccs%kill_bimg
        if( allocated(cc_sz) ) deallocate(cc_sz)
    end subroutine automask3D_binarize

    subroutine density_inoutside_mask( img, lp, msk, nin, nout, nmsk, cccen )
        use simple_segmentation
        use simple_image_bin, only: image_bin
        class(image), intent(inout) :: img
        real,         intent(in)    :: lp, msk
        integer,      intent(out)   :: nin, nout, nmsk
        real,         intent(out)   :: cccen(2)
        real, allocatable :: ccsizes(:)
        type(image_bin) :: img_bin, cc_img
        integer         :: loc, ldim(3)
        real            :: smpd
        ldim = img%get_ldim()
        smpd = img%get_smpd()
        call img_bin%new_bimg(ldim, smpd, wthreads=.false.)
        call img_bin%copy_fast(img)
        call cc_img%new_bimg( ldim, smpd, wthreads=.false.)
        call img_bin%zero_edgeavg
        ! low-pass filter
        call img_bin%bp(0., lp)
        ! binarize with Otsu
        call otsu_img(img_bin)
        call img_bin%set_imat
        ! find the largest connected component
        call img_bin%find_ccs(cc_img)
        ccsizes = cc_img%size_ccs()
        loc     = maxloc(ccsizes,dim=1)
        ! turn it into a binary image for mask creation
        call cc_img%cc2bin(loc) ! the cc's label is now "1"
        call cc_img%masscen_cc(1, cccen)
        call cc_img%density_inoutside(msk, nin, nout, nmsk)
        call img_bin%kill_bimg
        call cc_img%kill_bimg
        if( allocated(ccsizes) ) deallocate(ccsizes)
    end subroutine density_inoutside_mask

    ! The 2D automasking settings of `params`, with ngrow, winsz and `edge`.
    function automask2D_settings_from( params, ngrow, winsz, edge ) result( settings )
        class(parameters), intent(in) :: params
        integer,           intent(in) :: ngrow, winsz, edge
        type(automask2D_settings) :: settings
        settings%amsklp   = params%amsklp
        settings%ngrow    = ngrow
        settings%winsz    = winsz
        settings%edge     = edge
        settings%l_tight  = trim(params%automsk).eq.'tight'
        settings%msk      = params%msk
        settings%box_crop = params%box_crop
        settings%msk_crop = params%msk_crop
        settings%l_writer = params%part.eq.1
    end function automask2D_settings_from

    subroutine automask2D_params( params, imgs, ngrow, winsz, edge, diams, shifts, write2disk, min_diams, verbose )
        class(parameters),              intent(in)    :: params
        class(image),                   intent(inout) :: imgs(:)
        integer,                        intent(in)    :: ngrow, winsz, edge
        real,    allocatable,           intent(inout) :: diams(:), shifts(:,:)
        logical, optional,              intent(in)    :: write2disk
        real,    optional, allocatable, intent(inout) :: min_diams(:)
        logical, optional,              intent(in)    :: verbose
        call automask2D_set(automask2D_settings_from(params, ngrow, winsz, edge), imgs, diams, shifts,&
            &write2disk=write2disk, min_diams=min_diams, verbose=verbose)
    end subroutine automask2D_params

    subroutine automask2D_set( settings, imgs, diams, shifts, write2disk, min_diams, verbose )
        type(automask2D_settings),      intent(in)    :: settings
        class(image),                   intent(inout) :: imgs(:)
        real,    allocatable,           intent(inout) :: diams(:), shifts(:,:)
        logical, optional,              intent(in)    :: write2disk
        real,    optional, allocatable, intent(inout) :: min_diams(:)
        logical, optional,              intent(in)    :: verbose
        type(image_bin), allocatable :: cc_img(:)
        type(image_bin) :: cc_min_dist
        integer         :: i, n
        real            :: mm(2), shift(2)
        logical         :: l_write, l_verbose
        n = size(imgs)
        l_write = .false.
        if( present(write2disk) ) l_write = write2disk
        l_write = l_write .and. settings%l_writer
        l_verbose = .true.
        if( present(verbose) ) l_verbose = verbose
        if( allocated(diams)     ) deallocate(diams)
        if( allocated(shifts)    ) deallocate(shifts)
        ! allocate
        allocate(diams(n), shifts(n,2), source=0.)
        allocate(cc_img(n))
        if( l_verbose )then
            if( settings%l_tight )then
                write(logfhandle,'(A)') '>>> 2D AUTOMASKING, TIGHT'
            else
                write(logfhandle,'(A)') '>>> 2D AUTOMASKING'
            endif
        endif
        call imgs(1)%memoize_mask_coords
        !$omp parallel do default(shared) private(i,shift) schedule(static) proc_bind(close)
        do i = 1,n
            call automask2D_binary_one(settings, imgs(i), cc_img(i), diams(i), shift)
            shifts(i,:) = shift
            ! apply cosine egde to soften mask (to avoid Fourier artefacts)
            call imgs(i)%zero_and_unflag_ft
            call cc_img(i)%cos_edge(settings%edge,imgs(i))
        end do
        !$omp end parallel do
        if( present(min_diams) ) then
            if( allocated(min_diams) ) deallocate(min_diams)
            allocate(min_diams(n))
            do i = 1,n
                call cc_min_dist%copy(cc_img(i))
                call cc_min_dist%distance_transform()
                mm = cc_min_dist%minmax()
                min_diams(i) = 2.*mm(2)*imgs(i)%get_smpd()
                write(logfhandle,'(A,I0,A,F7.2,A)') '>>> MIN DIAMETER OF MASK FOR IMAGE ', i, ': ', min_diams(i), ' A'
                call cc_min_dist%kill_bimg()
            end do
        end if
        ! destruct
        do i = 1,n
            if( l_write )then
                call cc_img(i)%write(string('binarized_automask2D.mrc'), i)
                call imgs(i)%write(string('masks_automask2D.mrc'), i)
            endif
            call cc_img(i)%kill_bimg
        end do
        deallocate(cc_img)
    end subroutine automask2D_set

    ! The mask diameter for a particle measured on the automasks of its class averages or
    ! references (make_pickrefs and the stream's initial analysis): the largest automask diameter
    ! diam_max (A), widened by two soft edges and capped at the images' box `box` (pixels of
    ! smpd A), is the particle box box_for_pick, of size moldiam (A); the mask diameter
    ! mskdiam is MSK_EXP_FAC times that (A).
    pure subroutine automask2D_mskdiam( diam_max, smpd, box, box_for_pick, moldiam, mskdiam )
        real,    intent(in)  :: diam_max, smpd
        integer, intent(in)  :: box
        integer, intent(out) :: box_for_pick
        real,    intent(out) :: moldiam, mskdiam
        box_for_pick = min(round2even(diam_max / smpd + 2. * COSMSKHALFWIDTH), box)
        moldiam      = smpd * real(box_for_pick)
        mskdiam      = moldiam * MSK_EXP_FAC
    end subroutine automask2D_mskdiam

    subroutine automask2D_binary_one( settings, img, bin_mask, diam, shift, l_fallback_spherical )
        type(automask2D_settings), intent(in)    :: settings
        class(image),              intent(in)    :: img
        type(image_bin),           intent(inout) :: bin_mask
        real,                      intent(out)   :: diam, shift(2)
        logical, optional,         intent(in)    :: l_fallback_spherical
        real, allocatable :: ccsizes(:)
        type(image_bin) :: img_bin
        integer         :: loc, ldim(3), ngrow, winsz, edge
        real            :: smpd, xyz(3), mskrad
        logical         :: l_spherical_fallback
        ngrow = settings%ngrow
        winsz = settings%winsz
        edge  = settings%edge
        l_spherical_fallback = .true.
        if( present(l_fallback_spherical) ) l_spherical_fallback = l_fallback_spherical
        ldim = img%get_ldim()
        smpd = img%get_smpd()
        mskrad = automask2D_mskrad(settings, ldim)
        call img_bin%new_bimg(ldim, smpd, wthreads=.false.)
        call img_bin%copy_fast(img)
        call bin_mask%new_bimg(ldim, smpd, wthreads=.false.)
        call img_bin%zero_edgeavg
        ! dampens below zero (object positive in class averages/reprojs)
        call img_bin%div_below(0.,10.)
        ! low-pass filter
        call img_bin%bp(0., settings%amsklp)
        ! filter with non-local means
        call img_bin%NLmean2D
        ! binarize with Otsu
        call otsu_img(img_bin, mskrad=mskrad, positive=settings%l_tight)
        call img_bin%masscen(xyz)
        shift = xyz(:2)
        call img_bin%set_imat
        ! grow ngrow layers
        if( ngrow > 0 ) call img_bin%grow_bins(ngrow)
        ! find the largest connected component
        call img_bin%find_ccs(bin_mask)
        ccsizes = bin_mask%size_ccs()
        loc     = maxloc(ccsizes,dim=1)
        ! estimate its diameter
        call bin_mask%diameter_cc(loc, diam)
        if( diam <= TINY )then
            shift = 0.
            if( l_spherical_fallback )then
                diam  = 2.*max(1., mskrad-real(edge)-COSMSKHALFWIDTH)*smpd
                call bin_mask%disc(ldim, smpd, diam/(2.*smpd))
                call bin_mask%set_imat
            else
                diam = 0.
                call bin_mask%new_bimg(ldim, smpd, wthreads=.false.)
            endif
        else if( l_spherical_fallback .and. diam > 2.*(mskrad+real(ngrow))*smpd )then
            ! incorrect component was chosen, fall back on circular support
            shift = 0.
            diam  = 2.*max(1., mskrad-real(edge)-COSMSKHALFWIDTH)*smpd
            call bin_mask%disc(ldim, smpd, diam/(2.*smpd))
            call bin_mask%set_imat
        else
            ! turn it into a binary image for mask creation
            call bin_mask%cc2bin(loc)
            call bin_mask%masscen(xyz)
            shift = xyz(:2)
            ! median filter to smoothen
            if( winsz > 0 )then
                call bin_mask%real_space_filter(winsz, 'median')
                call bin_mask%set_imat
            endif
            ! fill-in holes
            call bin_mask%set_edgecc2background
        endif
        call img_bin%kill_bimg
        if( allocated(ccsizes) ) deallocate(ccsizes)
    end subroutine automask2D_binary_one

    real function automask2D_mskrad( settings, ldim )
        type(automask2D_settings), intent(in) :: settings
        integer,                   intent(in) :: ldim(3)
        real :: max_mskrad
        max_mskrad = max(1., real(ldim(1)) / 2. - COSMSKHALFWIDTH - 1.)
        automask2D_mskrad = settings%msk
        if( settings%box_crop > 0 .and. ldim(1) == settings%box_crop .and. settings%msk_crop > TINY )then
            automask2D_mskrad = settings%msk_crop
        endif
        if( automask2D_mskrad <= TINY ) automask2D_mskrad = max_mskrad
        automask2D_mskrad = min(automask2D_mskrad, max_mskrad)
    end function automask2D_mskrad

    ! A mask file (mskfile) on a working grid. The file holds weights in [0,1] (within 1e-6, a voxel above 0.5) at the
    ! particles' box; Fourier-cropped to box_t at smpd_t, clamped to [0,1] and set to zero below MSKFILE_FLOOR, where
    ! the crop rings, so that no weight is left outside the mask. tag names the use in the log
    subroutine read_mskfile( mskfile, box, smpd, mskdiam, box_t, smpd_t, img, tag )
        use simple_defs_volume, only: MSKFILE_FLOOR
        class(string),    intent(in)    :: mskfile
        integer,          intent(in)    :: box, box_t
        real,             intent(in)    :: smpd, mskdiam, smpd_t
        class(image),     intent(inout) :: img
        character(len=*), intent(in)    :: tag
        real, pointer :: rp(:,:,:)
        type(image) :: nat, rc
        real        :: vmin, vmax, frac_out, occ_box_n, occ_sph_n, occ_box_t, occ_sph_t
        integer     :: ldim(3), ifoo, n
        if( mskfile%is_blank() ) THROW_HARD('mskfile is not set; read_mskfile')
        call find_ldim_nptcls(mskfile, ldim, ifoo)
        if( ldim(1) /= ldim(2) .or. ldim(1) /= ldim(3) ) THROW_HARD('mskfile must be a cubic volume')
        if( ldim(1) /= box ) THROW_HARD('mskfile box differs from the particle box')
        ! the weights at the native box: their range, and the occupancy the resampling diagnostic compares with
        call nat%new(ldim, smpd)
        call nat%read(mskfile)
        call nat%get_rmat_ptr(rp)
        vmin = minval(rp(1:box,1:box,1:box))
        vmax = maxval(rp(1:box,1:box,1:box))
        if( vmin < -1.e-6 .or. vmax > 1. + 1.e-6 ) THROW_HARD('mskfile has values outside [0,1]: '//mskfile%to_char())
        if( .not. any(rp(1:box,1:box,1:box) > 0.5) ) THROW_HARD('mskfile has no voxel above 0.5: '//mskfile%to_char())
        call occupancy(rp, box, 0.5*mskdiam/smpd, occ_box_n, occ_sph_n)
        call nat%kill
        ! Fourier crop to the working grid; the result is copied into a fresh image of the target box so
        ! that its buffers are exactly the target's (the in-place clip keeps the native allocation)
        call rc%read_and_crop(mskfile, smpd, box_t, smpd_t)
        if( rc%is_ft() ) call rc%ifft
        call rc%get_rmat_ptr(rp)
        n        = box_t**3
        vmin     = minval(rp(1:box_t,1:box_t,1:box_t))
        vmax     = maxval(rp(1:box_t,1:box_t,1:box_t))
        frac_out = real(count(rp(1:box_t,1:box_t,1:box_t) < 0.0 .or. rp(1:box_t,1:box_t,1:box_t) > 1.0)) / real(n)
        rp(1:box_t,1:box_t,1:box_t) = min(1.0, max(0.0, rp(1:box_t,1:box_t,1:box_t)))
        where( rp(1:box_t,1:box_t,1:box_t) < MSKFILE_FLOOR ) rp(1:box_t,1:box_t,1:box_t) = 0.0
        if( .not. any(rp(1:box_t,1:box_t,1:box_t) > 0.0) ) THROW_HARD('mskfile is empty after resampling')
        call occupancy(rp, box_t, 0.5*mskdiam/smpd_t, occ_box_t, occ_sph_t)
        call img%new([box_t,box_t,box_t], smpd_t)
        call img%set_rmat(rp(1:box_t,1:box_t,1:box_t), .false.)
        call rc%kill
        write(logfhandle,'(A,A,A,I0,A,F7.3,A,F6.3,A,F6.3,A,F7.4)') '>>> MSKFILE (', trim(tag), &
            &'): at box ', box_t, ' smpd ', smpd_t, ': before clamp min=', vmin, ' max=', vmax, &
            &' out-of-[0,1] fraction=', frac_out
        write(logfhandle,'(A,F6.3,A,F6.3,A,F6.3,A,F6.3)') '>>> MSKFILE occupancy (weight>0): native box ', &
            &occ_box_n, ' / sphere ', occ_sph_n, '  ->  target box ', occ_box_t, ' / sphere ', occ_sph_t
        call flush(logfhandle)

    contains

        subroutine occupancy( v, nb, rad, f_box, f_sph )
            real,    intent(in)  :: v(:,:,:)
            integer, intent(in)  :: nb
            real,    intent(in)  :: rad
            real,    intent(out) :: f_box, f_sph
            integer :: i, j, k, c, nin, nsph
            real    :: r2, rad2
            c = nb/2 + 1; rad2 = rad*rad
            nin = 0; nsph = 0
            do k = 1, nb
                do j = 1, nb
                    do i = 1, nb
                        r2 = real((i-c)**2 + (j-c)**2 + (k-c)**2)
                        if( r2 <= rad2 )then
                            nsph = nsph + 1
                            if( v(i,j,k) > 0.0 ) nin = nin + 1
                        endif
                    end do
                end do
            end do
            f_box = real(count(v(1:nb,1:nb,1:nb) > 0.0)) / real(nb)**3
            f_sph = 0.0
            if( nsph > 0 ) f_sph = real(nin) / real(nsph)
        end subroutine occupancy

    end subroutine read_mskfile

end module simple_image_msk
