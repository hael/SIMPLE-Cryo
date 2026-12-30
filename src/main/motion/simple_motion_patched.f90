!@descr: patched-based anisotropic motion correction
module simple_motion_patched
use simple_core_module_api
use simple_parameters,           only: parameters
use simple_image,                only: warp_stack_and_sum
use simple_motion_align_batch,   only: motion_align_batch, NALIGN_STEPS, NALIGN_COUNTS
use simple_motion_correct_utils, only: pix2polycoords, patch_poly, apply_patch_poly
use simple_rnd,                  only: rnd_key
use CPlot2D_wrapper_module
implicit none
private
public :: motion_patched
#include "simple_local_flags.inc"

! module global constants
real,    parameter :: TOL         = 1e-6 ! tolerance parameter
real,    parameter :: TRS_DEFAULT = 5.
integer, parameter :: PATCH_PDIM  = 18   ! dimension of fitted polynomial

type :: motion_patched
    private
    logical                        :: existence
    class(parameters), pointer     :: p_ptr => null()
    real,              allocatable :: shifts_patches(:,:,:,:)
    real,              allocatable :: shifts_patches_for_fit(:,:,:,:)
    real,              allocatable :: global_shifts(:,:)         ! isotropic solution
    real,              allocatable :: frameweights(:)
    real,              allocatable :: patch_centers(:,:,:)       ! patches centers
    integer,           allocatable :: updateres(:,:)
    integer,           allocatable :: lims_patches(:,:,:,:)      ! patches corners
    type(string)                   :: shift_fname
    integer                        :: nframes
    integer                        :: ldim(3)                    ! size of entire frame, reference
    integer                        :: ldim_patch(3)              ! size of one patch
    integer                        :: npatch(2)                  ! # of patches in the x/y dimension
    integer                        :: fixed_frame        = 1     ! frame of reference for alignment
    integer                        :: interp_fixed_frame = 1     ! frame of reference for interpolation
    real                           :: smpd               = 0.
    real                           :: bfactor            = -1.
    real(dp)                       :: poly_coeffs(PATCH_PDIM,2)  ! coefficients of fitted polynomial
    real                           :: polyfit_rmsd(2)            ! polynomial fitting goodness of fit
    real                           :: trs
    real                           :: lp
    real,              public      :: hp
    logical                        :: has_global_shifts
    logical                        :: has_frameweights = .false.
    logical                        :: fitshifts        = .false.
    ! benchmarking (L_BENCH_GLOB): the last correct's wall seconds, and those of the search's steps
    real(dp)                       :: rt_search = 0._dp, rt_fit = 0._dp, rt_plot = 0._dp
    real(dp)                       :: rt_steps(NALIGN_STEPS) = 0._dp
    integer                        :: counts(NALIGN_COUNTS)  = 0 ! what the aligner counted in the last search
  contains
    ! Constructors
    procedure                           :: new
    procedure, private                  :: allocate_patches, deallocate_patches
    ! Drivers & algorithms
    procedure                           :: correct
    ! Specific methods
    procedure, private                  :: det_shifts
    ! Generic routine
    procedure, private                  :: set_size_frames_ref
    procedure, private                  :: fit_polynomial
    procedure, private                  :: get_local_shift
    procedure, private                  :: plot_shifts
    procedure                           :: set_frameweights
    procedure                           :: set_fitshifts
    procedure                           :: set_poly_coeffs, get_poly_coeffs
    procedure                           :: set_fixed_frame
    procedure                           :: set_interp_fixed_frame
    procedure                           :: set_nframes
    procedure                           :: set_bfactor
    procedure                           :: get_poly4star
    procedure                           :: get_polyfit_rmsd
    procedure                           :: gen_micrograph
    procedure                           :: add_bench
    ! Destructor
    procedure                           :: kill
end type motion_patched

contains

    ! CONSTRUCTORS

    subroutine new( self, params, npatch, trs )
        class(motion_patched),       intent(inout) :: self
        class(parameters), target,   intent(in)    :: params
        integer,                     intent(in)    :: npatch(2)
        real,              optional, intent(in)    :: trs
        call self%kill()
        self%npatch = npatch
        self%trs    = TRS_DEFAULT
        if (present(trs)) self%trs = trs
        self%p_ptr => params
        allocate(self%updateres(self%npatch(1),self%npatch(2)),&
                &self%patch_centers(self%npatch(1),self%npatch(2),2),&
                &self%lims_patches(self%npatch(1),self%npatch(2),2,2))
        self%updateres   = 0
        self%lp          = -1.
        self%hp          = -1.
        self%fixed_frame = 1
        self%bfactor     = -1.
        self%existence = .true.
    end subroutine new

    subroutine allocate_patches( self )
        class(motion_patched), intent(inout) :: self
        call self%deallocate_patches()
        allocate(self%shifts_patches(2,     self%nframes, self%npatch(1), self%npatch(2)),&
            &self%shifts_patches_for_fit(2, self%nframes, self%npatch(1), self%npatch(2)))
        self%shifts_patches         = 0.
        self%shifts_patches_for_fit = 0.
    end subroutine allocate_patches

    subroutine deallocate_patches( self )
        class(motion_patched), intent(inout) :: self
        if (allocated(self%shifts_patches))         deallocate(self%shifts_patches)
        if (allocated(self%shifts_patches_for_fit)) deallocate(self%shifts_patches_for_fit)
    end subroutine deallocate_patches

    ! DRIVERS

    ! The frames are a stack in real space, the frame index last, of sampling smpd. draw_scope keys the patches'
    ! random start shifts: the run's seed, the movie and this pass over it
    subroutine correct( self, hp, smpd, frames, shift_fname, draw_scope, global_shifts )
        class(motion_patched),       intent(inout) :: self
        real,                        intent(in)    :: hp, smpd
        real, contiguous,            intent(in)    :: frames(:,:,:)
        class(string),               intent(inout) :: shift_fname
        type(rnd_key),               intent(in)    :: draw_scope
        real, optional, allocatable, intent(in)    :: global_shifts(:,:)
        integer(timer_int_kind) :: t
        integer                 :: iframe
        ! prep
        self%hp          = hp
        self%lp          = self%p_ptr%lpstart
        self%updateres   = 0
        self%shift_fname = shift_fname%to_char() // C_NULL_CHAR
        if (allocated(self%global_shifts)) deallocate(self%global_shifts)
        self%has_global_shifts = .false.
        if (present(global_shifts)) then
            allocate(self%global_shifts(size(global_shifts, 1), size(global_shifts, 2)))
            self%global_shifts     = global_shifts
            self%has_global_shifts = .true.
        end if
        self%nframes = size(frames,3)
        self%ldim    = [size(frames,1), size(frames,2), 1]
        self%smpd    = smpd
        call self%allocate_patches()
        ! determines patch geometry
        call self%set_size_frames_ref()
        ! determine shifts for patches
        if( L_BENCH_GLOB ) t = tic()
        call self%det_shifts(frames, draw_scope)
        if( L_BENCH_GLOB ) self%rt_search = toc(t)
        ! deals with frame of reference convention
        select case(trim(self%p_ptr%mcconvention))
            case('first','relion')
                self%fixed_frame        = 1
                self%interp_fixed_frame = 1
                do iframe = 2, self%nframes
                    self%shifts_patches(1,iframe,:,:) = self%shifts_patches(1,iframe,:,:) - self%shifts_patches(1,1,:,:)
                    self%shifts_patches(2,iframe,:,:) = self%shifts_patches(2,iframe,:,:) - self%shifts_patches(2,1,:,:)
                enddo
                self%shifts_patches(:,1,:,:) = 0.
                self%shifts_patches_for_fit = self%shifts_patches
            case DEFAULT
                ! all good
        end select
        ! fit the polynomial model against determined shifts
        if( L_BENCH_GLOB ) t = tic()
        call self%fit_polynomial()
        if( L_BENCH_GLOB ) self%rt_fit = toc(t)
        ! report visual results
        if( L_BENCH_GLOB ) t = tic()
        call self%plot_shifts()
        if( L_BENCH_GLOB ) self%rt_plot = toc(t)
        shift_fname = self%shift_fname%to_char() // C_NULL_CHAR
    end subroutine correct

    ! SPECIFIC METHODS

    ! every patch's frames aligned together; patch (i,j) is number (j-1)*npatch(1)+i of the aligner and of the draws
    subroutine det_shifts( self, frames, draw_scope )
        class(motion_patched), intent(inout) :: self
        real, contiguous,      intent(in)    :: frames(:,:,:)
        type(rnd_key),         intent(in)    :: draw_scope
        type(motion_align_batch) :: aligner
        real(dp)                 :: corr_sum
        real                     :: shifts(self%nframes,2)
        integer                  :: corners(2,product(self%npatch)), iframe, i, j, ipatch
        self%shifts_patches = 0.
        ! no lower frequency than a patch holds
        self%hp = min(self%hp, real(self%ldim_patch(1))*self%smpd)
        do j = 1,self%npatch(2)
            do i = 1,self%npatch(1)
                corners(:,(j-1)*self%npatch(1)+i) = self%lims_patches(i,j,:,1)
            end do
        end do
        call aligner%new(self%p_ptr, self%ldim_patch(1:2), self%smpd, self%nframes, corners, self%hp, self%bfactor, &
            &self%fixed_frame, self%fitshifts)
        call aligner%align(frames, draw_scope, self%frameweights)
        ! summed in the patches' order
        corr_sum = 0._dp
        do j = 1,self%npatch(2)
            do i = 1,self%npatch(1)
                ipatch   = (j-1)*self%npatch(1)+i
                corr_sum = corr_sum + real(aligner%get_corr(ipatch),dp)
                call aligner%get_shifts(ipatch, shifts)
                ! making sure the shifts are in reference to fixed_frame
                do iframe = 1, self%nframes
                    self%shifts_patches(:,iframe,i,j) = shifts(iframe,:) - shifts(self%fixed_frame,:)
                end do
            end do
        end do
        self%rt_steps = aligner%get_step_seconds()
        self%counts   = aligner%get_counts()
        call aligner%kill
        self%shifts_patches_for_fit(:,:,:,:) = self%shifts_patches(:,:,:,:)
        write(logfhandle,'(A,F6.3)')'>>> AVERAGE PATCH & FRAMES CORRELATION: ', corr_sum / real(product(self%npatch),dp)
    end subroutine det_shifts

    ! OTHER

    subroutine fit_polynomial( self )
        class(motion_patched), intent(inout) :: self
        real(dp) :: yx(self%nframes*self%npatch(1)*self%npatch(2))  ! along x
        real(dp) :: yy(self%nframes*self%npatch(1)*self%npatch(2))  ! along y
        real(dp) :: x(3,self%nframes*self%npatch(1)*self%npatch(2)) ! x,y,t
        real(dp) :: sig(self%nframes*self%npatch(1)*self%npatch(2))
        real(dp) :: v(PATCH_PDIM,PATCH_PDIM), w(PATCH_PDIM), chisq
        real     :: fitted_shift(2)
        integer  :: idx, iframe, i, j
        ! fitting
        sig = 1.d0
        idx = 0
        do iframe = 1, self%nframes
            do i = 1, self%npatch(1)
                do j = 1, self%npatch(2)
                    idx     = idx+1
                    yx(idx) = real(self%shifts_patches_for_fit(1,iframe,i,j),dp)
                    yy(idx) = real(self%shifts_patches_for_fit(2,iframe,i,j),dp)
                    x(1,idx) = pix2polycoords(real(self%patch_centers(i,j,1),dp), self%ldim(1))
                    x(2,idx) = pix2polycoords(real(self%patch_centers(i,j,2),dp), self%ldim(2))
                    x(3,idx) = real(iframe-self%fixed_frame,dp)
                end do
            end do
        end do
        call svd_multifit(x,yx,sig,self%poly_coeffs(:,1),v,w,chisq,patch_poly)
        call svd_multifit(x,yy,sig,self%poly_coeffs(:,2),v,w,chisq,patch_poly)
        ! goodness of fit
        idx = 0
        self%polyfit_rmsd = 0.
        do iframe = 1,self%nframes
            do i = 1,self%npatch(1)
                do j = 1,self%npatch(2)
                    idx = idx+1
                    call self%get_local_shift(iframe, self%patch_centers(i,j,1),self%patch_centers(i,j,2),fitted_shift)
                    self%polyfit_rmsd(1) = self%polyfit_rmsd(1) + real((fitted_shift(1)-yx(idx))**2.)
                    self%polyfit_rmsd(2) = self%polyfit_rmsd(2) + real((fitted_shift(2)-yy(idx))**2.)
                end do
            end do
        end do
        self%polyfit_rmsd = sqrt(self%polyfit_rmsd/real(self%nframes*self%npatch(1)*self%npatch(2)))
    end subroutine fit_polynomial

    subroutine plot_shifts( self )
        class(motion_patched), intent(inout) :: self
        real, parameter :: SCALE = 40.
        type(string)          :: title
        type(CPlot2D_type)    :: plot2D
        type(CDataSet_type)   :: dataSetStart, dataSet, fit, patch_start
        type(CDataPoint_type) :: point2, p_fit, point
        type(string)          :: ps2pdf_cmd, fname_pdf
        integer               :: l, ipx,ipy, iframe, j, iostat
        real                  :: shifts(self%nframes,2), loc_shift(2), ref_shift(2), xcenter,ycenter, cx,cy
        call CPlot2D__new(plot2D, self%shift_fname%to_char())
        call CPlot2D__SetXAxisSize(plot2D, 600._c_double)
        call CPlot2D__SetYAxisSize(plot2D, 600._c_double)
        call CPlot2D__SetDrawLegend(plot2D, C_FALSE)
        call CPlot2D__SetFlipY(plot2D, C_TRUE)
        xcenter = real(self%ldim(1))/2.
        ycenter = real(self%ldim(2))/2.
        if (self%has_global_shifts) then
            ! centering to first frame for display only
            shifts      = self%global_shifts
            shifts(:,1) = shifts(:,1) - shifts(1,1)
            shifts(:,2) = shifts(:,2) - shifts(1,2)
            ! plot
            call CDataSet__new(dataSet)
            call CDataSet__SetDrawMarker(dataSet, C_FALSE)
            call CDataSet__SetDatasetColor(dataSet, 0.0_c_double, 0.0_c_double, 1.0_c_double)
            do j = 1, self%nframes
                call CDataPoint__new2( real(xcenter + SCALE * shifts(j, 1), c_double), &
                                      &real(ycenter + SCALE * shifts(j, 2), c_double), point)
                call CDataSet__AddDataPoint(dataSet, point)
                call CDataPoint__delete(point)
            end do
            call CPlot2D__AddDataSet(plot2D, dataset)
            call CDataSet__delete(dataset)
        end if
        call CDataSet__new(dataSetStart)
        call CDataSet__SetDrawMarker(dataSetStart, C_TRUE)
        call CDataSet__SetMarkerSize(dataSetStart,5._c_double)
        call CDataSet__SetDatasetColor(dataSetStart, 1.0_c_double,0.0_c_double,0.0_c_double)
        call CDataPoint__new2(real(xcenter,c_double), real(ycenter,c_double), point2)
        call CDataSet__AddDataPoint(dataSetStart, point2)
        call CPlot2D__AddDataSet(plot2D, dataSetStart)
        do ipx = 1, self%npatch(1)
            do ipy = 1, self%npatch(2)
                cx = self%patch_centers(ipx, ipy, 1)
                cy = self%patch_centers(ipx, ipy, 2)
                ! centering to first frame for display only
                shifts(:,1) = self%shifts_patches_for_fit(1,:,ipx,ipy)
                shifts(:,2) = self%shifts_patches_for_fit(2,:,ipx,ipy)
                shifts(:,1) = shifts(:,1) - shifts(1,1)
                shifts(:,2) = shifts(:,2) - shifts(1,2)
                call self%get_local_shift(1,cx,cy, ref_shift)
                ref_shift = ref_shift - shifts(1,:)
                ! plot
                call CDataSet__new(patch_start)
                call CDataSet__SetDrawMarker(patch_start,C_TRUE)
                call CDataSet__SetMarkerSize(patch_start,5.0_c_double)
                call CDataSet__SetDatasetColor(patch_start,1.0_c_double,0.0_c_double,0.0_c_double)
                call CDataSet__new(fit)
                call CDataSet__SetDrawMarker(fit, C_FALSE)
                call CDataSet__SetDatasetColor(fit, 0.0_c_double,0.0_c_double,0.0_c_double)
                call CDataPoint__new2(real(cx,c_double), real(cy, c_double), p_fit)
                call CDataSet__AddDataPoint(patch_start, p_fit)
                call CDataPoint__delete(p_fit)
                do iframe = 1, self%nframes
                    call self%get_local_shift(iframe,cx,cy, loc_shift)
                    loc_shift = loc_shift - ref_shift
                    call CDataPoint__new2(real(cx + SCALE*loc_shift(1), c_double),&
                                         &real(cy + SCALE*loc_shift(2), c_double), p_fit)
                    call CDataSet__AddDataPoint(fit, p_fit)
                    call CDataPoint__delete(p_fit)
                end do
                call CPlot2D__AddDataSet(plot2D, fit)
                call CPlot2D__AddDataSet(plot2D, patch_start)
                call CDataSet__delete(patch_start)
                call CDataSet__delete(fit)
            end do
        end do
        call CDataset__delete(dataSet)
        call CDataset__delete(dataSetStart)
        call CDataPoint__delete(point2)
        title = 'X (in pixels; trajectory scaled by '//trim(int2str(nint(SCALE)))//')'//C_NULL_CHAR
        call CPlot2D__SetXAxisTitle(plot2D, title%to_char())
        title = 'Y (in pixels; trajectory scaled by '//trim(int2str(nint(SCALE)))//')'//C_NULL_CHAR
        call CPlot2D__SetYAxisTitle(plot2D, title%to_char())
        call CPlot2D__OutputPostScriptPlot(plot2D, self%shift_fname%to_char())
        call CPlot2D__delete(plot2D)
        ! conversion to PDF
        l = self%shift_fname%strlen_trim()
        self%shift_fname = self%shift_fname%to_char([1,l-1]) ! removing trailing C NULL character
        fname_pdf        = get_fbody(self%shift_fname,string('eps'))//'.pdf'
        ps2pdf_cmd       = 'gs -q -sDEVICE=pdfwrite -dNOPAUSE -dBATCH -dSAFER -dDEVICEWIDTHPOINTS=760&
        & -dDEVICEHEIGHTPOINTS=760 -sOutputFile='&
            //fname_pdf%to_char()//' '//self%shift_fname%to_char()
        call exec_cmdline(ps2pdf_cmd, suppress_errors=.true., exitstat=iostat)
        ! update name
        if( iostat == 0 )then
            call del_file(self%shift_fname)
            self%shift_fname = fname_pdf
        endif
    end subroutine plot_shifts

    ! produces shifts for 'polishing' close to relion 3 convention
    subroutine get_poly4star( self, polycoeffs, patch_shifts, patch_centers )
        class(motion_patched), intent(inout) :: self
        real(dp), allocatable, intent(inout) :: polycoeffs(:), patch_shifts(:,:,:,:), patch_centers(:,:,:)
        real(dp) :: yx(self%nframes*self%npatch(1)*self%npatch(2))  ! along x
        real(dp) :: yy(self%nframes*self%npatch(1)*self%npatch(2))  ! along y
        real(dp) :: x(3,self%nframes*self%npatch(1)*self%npatch(2)) ! x,y,t
        real(dp) :: sig(self%nframes*self%npatch(1)*self%npatch(2))
        real(dp) :: v(PATCH_PDIM,PATCH_PDIM), w(PATCH_PDIM), chisq
        integer  :: idx, iframe, i, j
        if( allocated(polycoeffs) )    deallocate(polycoeffs)
        if( allocated(patch_shifts) )  deallocate(patch_shifts)
        if( allocated(patch_centers) ) deallocate(patch_centers)
        allocate(polycoeffs(2*PATCH_PDIM),patch_shifts(2,self%nframes,self%npatch(1),self%npatch(2)),&
            &patch_centers(self%npatch(1),self%npatch(2),2),source=0.d0)
        idx = 0
        do iframe = 1, self%nframes
            do i = 1, self%npatch(1)
                do j = 1, self%npatch(2)
                    idx     = idx+1
                    yx(idx) = real(self%shifts_patches_for_fit(1,iframe,i,j)-self%shifts_patches_for_fit(1,1,i,j),dp)
                    yy(idx) = real(self%shifts_patches_for_fit(2,iframe,i,j)-self%shifts_patches_for_fit(2,1,i,j),dp)
                    x(1,idx) = pix2polycoords(real(self%patch_centers(i,j,1),dp), self%ldim(1))
                    x(2,idx) = pix2polycoords(real(self%patch_centers(i,j,2),dp), self%ldim(2))
                    x(3,idx) = real(iframe-1,dp)
                    patch_shifts(1,iframe,i,j) = yx(idx)
                    patch_shifts(2,iframe,i,j) = yy(idx)
                    patch_centers(i,j,:)       = real(self%patch_centers(i,j,:),dp)
                end do
            end do
        end do
        sig = 1.d0
        call svd_multifit(x,yx,sig,polycoeffs(           1:  PATCH_PDIM),v,w,chisq,patch_poly)
        call svd_multifit(x,yy,sig,polycoeffs(PATCH_PDIM+1:2*PATCH_PDIM),v,w,chisq,patch_poly)
    end subroutine get_poly4star

    function get_polyfit_rmsd( self )result( rmsd )
        class(motion_patched), intent(in) :: self
        real :: rmsd(2)
        rmsd = self%polyfit_rmsd
    end function get_polyfit_rmsd

    pure subroutine get_local_shift( self, iframe, x, y, shift )
        class(motion_patched), intent(in)  :: self
        integer,               intent(in)  :: iframe
        real,                  intent(in)  :: x, y
        real,                  intent(out) :: shift(2)
        real(dp) :: t, xx, yy
        t  = real(iframe-self%fixed_frame, dp)
        xx = pix2polycoords(real(x,dp), self%ldim(1))
        yy = pix2polycoords(real(y,dp), self%ldim(2))
        shift(1) = apply_patch_poly(self%poly_coeffs(:,1), xx,yy,t)
        shift(2) = apply_patch_poly(self%poly_coeffs(:,2), xx,yy,t)
    end subroutine get_local_shift

    ! the micrograph: the weighted sum of the frames of a stack in real space, each warped by the polynomial model
    subroutine gen_micrograph( self, frames, weights, mic )
        class(motion_patched), intent(in)  :: self
        real, contiguous,      intent(in)  :: frames(:,:,:)
        real,                  intent(in)  :: weights(:)
        real,                  intent(out) :: mic(:,:)
        call warp_stack_and_sum(frames, weights, self%interp_fixed_frame, self%fixed_frame, self%poly_coeffs, mic)
    end subroutine gen_micrograph

    subroutine set_size_frames_ref( self )
        class(motion_patched), intent(inout) :: self
        integer :: i,j
        real    :: cen, dist
        self%ldim_patch(1) = round2even(real(self%ldim(1)) / real(self%npatch(1)))
        self%ldim_patch(2) = round2even(real(self%ldim(2)) / real(self%npatch(2)))
        self%ldim_patch(3) = 1
        ! fftw friendly size
        self%ldim_patch(1) = find_larger_magic_box(self%ldim_patch(1))
        self%ldim_patch(2) = find_larger_magic_box(self%ldim_patch(2))
        ! along X
        ! limits & center first patches
        self%lims_patches(1,:,1,1) = 1
        self%lims_patches(1,:,1,2) = self%ldim_patch(1)
        self%patch_centers(1,:,1)  = sum(self%lims_patches(1,:,1,1:2),dim=2) / 2.
        ! limits & center last patches
        self%lims_patches(self%npatch(1),:,1,1) = self%ldim(1)-self%ldim_patch(1)+1
        self%lims_patches(self%npatch(1),:,1,2) = self%ldim(1)
        self%patch_centers(self%npatch(1),:,1)  = sum(self%lims_patches(self%npatch(1),:,1,1:2),dim=2) / 2.
        ! adjust other patch centers to be evenly spread
        dist = real(self%patch_centers(self%npatch(1),1,1)-self%patch_centers(1,1,1)+1) / real(self%npatch(1)-1)
        do i=2,self%npatch(1)-1
            cen = self%patch_centers(1,1,1) + real(i-1)*dist
            self%lims_patches(i,:,1,1) = ceiling(cen) - self%ldim_patch(1)/2
            self%lims_patches(i,:,1,2) = self%lims_patches(i,:,1,1) + self%ldim_patch(1) - 1
            self%patch_centers(i,:,1)  = sum(self%lims_patches(i,:,1,1:2),dim=2) / 2.
        enddo
        ! along Y
        self%lims_patches(:,1,2,1) = 1
        self%lims_patches(:,1,2,2) = self%ldim_patch(2)
        self%patch_centers(:,1,2)  = sum(self%lims_patches(:,1,2,1:2),dim=2) / 2.
        self%lims_patches(:,self%npatch(2),2,1) = self%ldim(2)-self%ldim_patch(2)+1
        self%lims_patches(:,self%npatch(2),2,2) = self%ldim(2)
        self%patch_centers(:,self%npatch(2),2)  = sum(self%lims_patches(:,self%npatch(2),2,1:2),dim=2) / 2.
        dist = real(self%patch_centers(1,self%npatch(2),2)-self%patch_centers(1,1,2)+1) / real(self%npatch(2)-1)
        do j=2,self%npatch(2)-1
            cen = self%patch_centers(1,1,2) + real(j-1)*dist
            self%lims_patches(:,j,2,1) = ceiling(cen) - self%ldim_patch(2)/2
            self%lims_patches(:,j,2,2) = self%lims_patches(:,j,2,1) + self%ldim_patch(2) - 1
            self%patch_centers(:,j,2)  = sum(self%lims_patches(:,j,2,1:2),dim=2) /2.
        enddo
    end subroutine set_size_frames_ref

    subroutine set_frameweights( self, frameweights )
        class(motion_patched), intent(inout) :: self
        real, allocatable,     intent(in)    :: frameweights(:)
        integer :: nlen
        nlen = size(frameweights)
        if (allocated(self%frameweights)) deallocate(self%frameweights)
        allocate(self%frameweights(nlen), source=frameweights)
        self%has_frameweights = .true.
    end subroutine set_frameweights

    subroutine set_fitshifts( self, fitshifts )
        class(motion_patched), intent(inout) :: self
        logical,               intent(in)    :: fitshifts
        self%fitshifts = fitshifts
    end subroutine set_fitshifts

    subroutine set_poly_coeffs( self, p )
        class(motion_patched), intent(inout) :: self
        real(dp),              intent(in)    :: p(PATCH_PDIM,2)
        self%poly_coeffs = p
    end subroutine set_poly_coeffs

    subroutine get_poly_coeffs( self, p )
        class(motion_patched), intent(inout) :: self
        real(dp), allocatable, intent(inout) :: p(:)
        if(allocated(p)) deallocate(p)
        allocate(p(2*PATCH_PDIM),source=0.d0)
        p(1:PATCH_PDIM) = self%poly_coeffs(:,1)
        p(PATCH_PDIM+1:) = self%poly_coeffs(:,2)
    end subroutine get_poly_coeffs

    subroutine set_fixed_frame( self, fixed_frame )
        class(motion_patched), intent(inout) :: self
        integer,               intent(in)    :: fixed_frame
        self%fixed_frame = fixed_frame
    end subroutine set_fixed_frame

    subroutine set_interp_fixed_frame( self, fixed_frame )
        class(motion_patched), intent(inout) :: self
        integer,               intent(in)    :: fixed_frame
        self%interp_fixed_frame = fixed_frame
    end subroutine set_interp_fixed_frame

    subroutine set_nframes( self, n )
        class(motion_patched), intent(inout) :: self
        integer,               intent(in)    :: n
        self%nframes = n
    end subroutine set_nframes

    subroutine set_bfactor( self, bfac )
        class(motion_patched), intent(inout) :: self
        real,                  intent(in)    :: bfac
        self%bfactor = bfac
    end subroutine set_bfactor

    ! BENCHMARK

    ! Adds the last correct's seconds and the aligner's counts to the sums of a movie, which may search its patches twice
    subroutine add_bench( self, rt_search, rt_fit, rt_plot, rt_steps, counts )
        class(motion_patched), intent(in)    :: self
        real(dp),              intent(inout) :: rt_search, rt_fit, rt_plot, rt_steps(NALIGN_STEPS)
        integer,               intent(inout) :: counts(NALIGN_COUNTS)
        rt_search = rt_search + self%rt_search
        rt_fit    = rt_fit    + self%rt_fit
        rt_plot   = rt_plot   + self%rt_plot
        rt_steps  = rt_steps  + self%rt_steps
        counts    = counts    + self%counts
    end subroutine add_bench

    ! DESTRUCTOR

    subroutine kill( self )
        class(motion_patched), intent(inout) :: self
        call self%deallocate_patches()
        if (allocated(self%frameweights))  deallocate(self%frameweights)
        if (allocated(self%updateres))     deallocate(self%updateres)
        if (allocated(self%patch_centers)) deallocate(self%patch_centers)
        if (allocated(self%lims_patches))  deallocate(self%lims_patches)
        if (allocated(self%global_shifts)) deallocate(self%global_shifts)
        self%has_frameweights = .false.
        self%existence        = .false.
        self%npatch = 0
        self%lp     = -1.
        self%p_ptr => null()
    end subroutine kill

end module simple_motion_patched
