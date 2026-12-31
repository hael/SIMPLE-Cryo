!@descr: the motion model of one movie: its drift and local motion in native pixels, the sizes its correction used, and its binary and STAR files
! Every displacement, coefficient, residual and position it holds is in pixels of the decoded native frame: its
! setters, its refit and both writers multiply by nothing. The sizes of the correction are saved for the readers
! to replay.
module simple_motion_model
use, intrinsic :: iso_fortran_env, only: int8, int32
use simple_core_module_api
use simple_parameters, only: parameters

implicit none

public :: motion_model
private
#include "simple_local_flags.inc"

integer,          parameter :: MODEL_VERSION = 0  ! of the polynomial's terms
integer,          parameter :: FILE_VERSION  = 2  ! native pixels, the correction's sizes, patch centres and bounds as positions
integer,          parameter :: MODELSZ       = 18 ! number of the models polynomial coefficients
! what a file of version 1 is refused with
character(len=*), parameter :: VERSION1_REFUSED = 'Motion model file version 1 uses scaled-grid coordinates. This build requires &
    &version 2, which uses native movie coordinates. Repeat motion correction before extracting or fractionating movie frames.'

type :: motion_model
    class(parameters), pointer     :: p_ptr => null()
    ! Files
    type(string)                   :: file_name
    type(string)                   :: movie
    type(string)                   :: gain
    character(len=STDLEN)          :: flipgain = 'no'
    ! The decoded native frame, whose pixels are the model's unit
    real                           :: smpd_movie
    integer                        :: ldim_movie(2)
    ! The sizes of the correction, an axis: the padded frame, the output of the Fourier crop and the delivered
    ! micrograph, from which a reader takes its ratios; the work grid, which no reader needs
    integer                        :: ldim_padded(2) = 0
    integer                        :: ldim_out(2)    = 0
    integer                        :: ldim_mic(2)    = 0
    integer                        :: ldim_work(2)   = 0
    real                           :: smpd                                             ! the micrograph's nominal sampling
    integer                        :: nframes
    integer                        :: total_nframes
    ! Dose
    real                           :: voltage
    real                           :: dose_per_frame
    real                           :: target_dose_per_frame
    real                           :: total_dose, accumulated_dose
    logical                        :: dw
    ! EER
    logical                        :: eer
    integer                        :: eer_fraction
    integer                        :: eer_upsampling = 1
    ! Stage drift
    real,              allocatable :: drift_offsets_x(:), drift_offsets_y(:)
    real,              allocatable :: frameweights(:)
    ! Local motion & patches: the centres and the first and last samples of the patches that were fitted, as
    ! one-based native positions
    integer                        :: npatch         = 0, nx_patch=0, ny_patch=0
    real,              allocatable :: patch_bounds(:,:,:,:)
    real,              allocatable :: patch_coords(:,:,:)
    real,              allocatable :: local_offsets_x(:,:,:), local_offsets_y(:,:,:)   ! Local offsets
    real                           :: rmsd_fit(2)    = 0.0                             ! of the polynomial fit, an axis
    logical                        :: patch_accepted = .true.
    ! Polynomial models
    integer                        :: fixed_frame                                      ! Index of reference frame
    real(dp)                       :: model_coeffs_x(MODELSZ), model_coeffs_y(MODELSZ) ! Polynomial model coefficients
    ! outliers
    integer,           allocatable :: outlier_coords(:,:)
    logical                        :: exists = .false.
  contains
    procedure          :: new
    procedure          :: add_patches
    procedure          :: set_patch_geometry
    procedure          :: set_drift_offsets
    procedure          :: set_local_offsets
    procedure          :: set_frameweights
    procedure          :: set_model_coeffs
    procedure          :: set_fit_rmsd
    procedure          :: set_outlier_coords
    procedure          :: refit_polynomial
    procedure          :: refit_weighted_polynomial
    procedure          :: write
    procedure, private :: write_doc
    procedure, private :: write_bin
    procedure          :: read
    procedure          :: display
    procedure          :: kill
end type motion_model

contains

    ! Movie inputs describe the original grid and physical sampling, before EER upsampling. The four sizes are
    ! those of the correction on the decoded grid: padded, work, output and micrograph; smpd is the micrograph's
    ! nominal sampling
    subroutine new( self, params, movie, ldim_movie, smpd_movie, nframes, ldim_padded, ldim_work, ldim_out, ldim_mic, smpd,&
        &total_nframes, fixed_frame, voltage, dose_per_frame, eer_fraction, gain )
        use simple_motion_correct_utils, only: eer_scale_movie_convention
        class(motion_model),         intent(inout) :: self
        class(parameters), target,   intent(in)    :: params
        class(string),               intent(in)    :: movie
        integer,                     intent(in)    :: ldim_movie(2)
        real,                        intent(in)    :: smpd_movie
        integer,                     intent(in)    :: nframes
        integer,                     intent(in)    :: ldim_padded(2), ldim_work(2), ldim_out(2), ldim_mic(2)
        real,                        intent(in)    :: smpd
        integer,                     intent(in)    :: total_nframes
        integer,                     intent(in)    :: fixed_frame
        real,                        intent(in)    :: voltage
        real,                        intent(in)    :: dose_per_frame
        integer,                     intent(in)    :: eer_fraction
        class(string),     optional, intent(in)    :: gain
        call self%kill
        self%p_ptr => params
        self%movie = simple_abspath(movie)
        if( present(gain) ) self%gain = gain
        self%flipgain   = uppercase(self%p_ptr%flipgain)
        self%eer        = fname2format(self%movie) == 'K'
        self%eer_upsampling = self%p_ptr%eer_upsampling
        ! Stored dimensions and sampling describe the decoded grid.
        self%ldim_movie = ldim_movie
        self%smpd_movie = smpd_movie
        if( self%eer )then
            call eer_scale_movie_convention(smpd_movie, ldim_movie, self%eer_upsampling, self%smpd_movie, self%ldim_movie)
        endif
        self%nframes    = nframes
        self%total_nframes = total_nframes
        self%ldim_padded = ldim_padded
        self%ldim_work   = ldim_work
        self%ldim_out    = ldim_out
        self%ldim_mic    = ldim_mic
        self%smpd        = smpd
        self%fixed_frame = fixed_frame
        self%voltage     = voltage
        self%dose_per_frame = dose_per_frame
        self%target_dose_per_frame = self%p_ptr%fraction_dose_target
        self%dw               = self%dose_per_frame > 0.001
        self%accumulated_dose = real(self%nframes) * self%dose_per_frame
        self%total_dose       = self%p_ptr%total_dose
        self%eer_fraction     = eer_fraction
        if( self%nframes < 0 .or. self%nx_patch < 0 .or. self%ny_patch < 0 )then
            THROW_HARD('invalid motion model array dimensions')
        endif
        if( any(self%ldim_padded < self%ldim_movie) .or. any(self%ldim_out < 1) .or. any(self%ldim_mic < 1) .or. &
            &any(self%ldim_mic > self%ldim_out) .or. any(self%ldim_work < 1) ) THROW_HARD('invalid motion model sizes')
        allocate(self%drift_offsets_x(self%nframes), self%drift_offsets_y(self%nframes))
        allocate(self%frameweights(self%nframes))
        self%drift_offsets_x = 0.0
        self%drift_offsets_y = 0.0
        self%frameweights    = 1. / real(self%nframes)
        self%exists = .true.
    end subroutine new

    ! room for nx x ny patches, their geometry, offsets and coefficients zero
    subroutine add_patches( self, nx, ny )
        class(motion_model), intent(inout) :: self
        integer,             intent(in)    :: nx, ny
        self%model_coeffs_x = 0.0d0
        self%model_coeffs_y = 0.0d0
        self%rmsd_fit       = 0.
        if( self%nx_patch /= nx .or. self%ny_patch /= ny )then
            self%nx_patch = nx
            self%ny_patch = ny
            self%npatch   = self%nx_patch * self%ny_patch
            if( allocated(self%patch_bounds) ) deallocate(self%patch_bounds)
            if( allocated(self%patch_coords) ) deallocate(self%patch_coords)
            if( allocated(self%local_offsets_x) ) deallocate(self%local_offsets_x)
            if( allocated(self%local_offsets_y) ) deallocate(self%local_offsets_y)
            allocate(self%patch_bounds(self%nx_patch, self%ny_patch, 2, 2), self%patch_coords(self%nx_patch, self%ny_patch, 2),&
                &self%local_offsets_x(self%nframes, self%nx_patch, self%ny_patch),&
                &self%local_offsets_y(self%nframes, self%nx_patch, self%ny_patch))
        endif
        self%patch_bounds    = 0.
        self%patch_coords    = 0.
        self%local_offsets_x = 0.
        self%local_offsets_y = 0.
    end subroutine add_patches

    ! The patches that were fitted: for patch (i,j) and axis a its centre coords(i,j,a) and its first and last
    ! samples bounds(i,j,a,1:2), one-based native positions
    subroutine set_patch_geometry( self, coords, bounds )
        class(motion_model), intent(inout) :: self
        real,                intent(in)    :: coords(:,:,:), bounds(:,:,:,:)
        logical :: valid_dimensions
        valid_dimensions = all(shape(coords) == [self%nx_patch, self%ny_patch, 2]) .and. &
            &all(shape(bounds) == [self%nx_patch, self%ny_patch, 2, 2])
        if( .not.valid_dimensions ) THROW_HARD('motion model patch-geometry dimensions do not match')
        self%patch_coords = coords
        self%patch_bounds = bounds
    end subroutine set_patch_geometry

    ! Operations on offsets

    subroutine set_drift_offsets( self, drift_x, drift_y )
        class(motion_model), intent(inout) :: self
        real,                intent(in)    :: drift_x(:), drift_y(:)
        character(len=:), allocatable :: error_message
        logical :: valid_dimensions
        valid_dimensions = size(drift_x) == self%nframes .and. size(drift_y) == self%nframes
        if( .not.valid_dimensions )then
            error_message = 'motion model drift-offset dimensions do not match: size(drift_x)='//&
                &int2str(size(drift_x))//', size(drift_y)='//int2str(size(drift_y))//&
                &', nframes='//int2str(self%nframes)
            THROW_HARD(error_message)
        endif
        self%drift_offsets_x = drift_x
        self%drift_offsets_y = drift_y
    end subroutine set_drift_offsets

    subroutine set_local_offsets( self, local_x, local_y )
        class(motion_model), intent(inout) :: self
        real,                intent(in)    :: local_x(:,:,:), local_y(:,:,:)
        integer :: expected_shape(3)
        logical :: valid_dimensions
        expected_shape = [self%nframes, self%nx_patch, self%ny_patch]
        valid_dimensions = all(shape(local_x) == expected_shape) .and. all(shape(local_y) == expected_shape)
        if( .not.valid_dimensions ) THROW_HARD('motion model local-offset dimensions do not match')
        self%local_offsets_x = local_x
        self%local_offsets_y = local_y
    end subroutine set_local_offsets

    subroutine set_model_coeffs( self, coeffs_x, coeffs_y )
        class(motion_model), intent(inout) :: self
        real(dp),            intent(in)    :: coeffs_x(MODELSZ), coeffs_y(MODELSZ)
        self%model_coeffs_x = coeffs_x
        self%model_coeffs_y = coeffs_y
    end subroutine set_model_coeffs

    ! the residual of the patch model's fit, an axis
    subroutine set_fit_rmsd( self, rmsd )
        class(motion_model), intent(inout) :: self
        real,                intent(in)    :: rmsd(2)
        self%rmsd_fit = rmsd
    end subroutine set_fit_rmsd

    subroutine set_frameweights( self, weights )
        class(motion_model), intent(inout) :: self
        real,                intent(in)    :: weights(:)
        if( size(weights) /= self%nframes ) THROW_HARD('motion model frame-weight dimensions do not match')
        if( .not. allocated(self%frameweights) ) allocate(self%frameweights(self%nframes))
        self%frameweights = weights
    end subroutine set_frameweights

    subroutine set_outlier_coords( self, coords )
        class(motion_model),  intent(inout) :: self
        integer, allocatable, intent(in)    :: coords(:,:)
        if( allocated(coords) )then
            if( size(coords,1) /= 2 ) THROW_HARD('motion model outlier coordinates must have two rows')
            if( allocated(self%outlier_coords) ) deallocate(self%outlier_coords)
            allocate(self%outlier_coords, source=coords)
        else
            if( allocated(self%outlier_coords) ) deallocate(self%outlier_coords)
        end if
    end subroutine set_outlier_coords

    ! Operations on local offsets/polynomial model

    ! the polynomial of the local offsets from ref_frame, over the native field, and its residual
    subroutine refit_polynomial( self, ref_frame )
        use simple_motion_correct_utils, only: pix2polycoords, fit_patch_poly
        class(motion_model), intent(inout) :: self
        integer,             intent(in)    :: ref_frame
        real(dp) :: x(self%nx_patch*self%ny_patch), y(self%nx_patch*self%ny_patch), coeffs(MODELSZ,2)
        real     :: shifts(self%nframes,2,self%nx_patch*self%ny_patch)
        integer  :: i, j, ip
        if( ref_frame < 1 .or. ref_frame > self%nframes ) THROW_HARD('Reference frame is out of range')
        if( self%npatch <= 0 ) THROW_HARD('Motion model contains no patch data')
        if( .not.allocated(self%patch_coords) ) THROW_HARD('Motion model patch coordinates are absent')
        if( .not.allocated(self%local_offsets_x) ) THROW_HARD('Motion model local x offsets are absent')
        if( .not.allocated(self%local_offsets_y) ) THROW_HARD('Motion model local y offsets are absent')
        if( self%npatch /= self%nx_patch*self%ny_patch ) THROW_HARD('Inconsistent motion model patch dimensions')
        do j = 1, self%ny_patch
            do i = 1, self%nx_patch
                ip             = (j-1)*self%nx_patch + i
                x(ip)          = pix2polycoords(real(self%patch_coords(i,j,1),dp), real(self%ldim_movie(1)-1,dp))
                y(ip)          = pix2polycoords(real(self%patch_coords(i,j,2),dp), real(self%ldim_movie(2)-1,dp))
                shifts(:,1,ip) = self%local_offsets_x(:,i,j)
                shifts(:,2,ip) = self%local_offsets_y(:,i,j)
            enddo
        enddo
        call fit_patch_poly(x, y, ref_frame, shifts, [1.,1.], coeffs, self%rmsd_fit)
        self%model_coeffs_x = coeffs(:,1)
        self%model_coeffs_y = coeffs(:,2)
    end subroutine refit_polynomial

    ! generates a polynomial with distance(from cx/y)-based weighted fitting; (cx,cy) a one-based native position
    subroutine refit_weighted_polynomial( self, ref_frame, cx, cy, px, py )
        use simple_motion_correct_utils, only: patch_poly, pix2polycoords, apply_patch_poly
        class(motion_model), intent(in)    :: self
        integer,             intent(in)    :: ref_frame
        real(dp),            intent(in)    :: cx, cy
        real(dp),            intent(inout) :: px(MODELSZ), py(MODELSZ)
        real(dp) :: yx(self%nframes*self%nx_patch*self%ny_patch)  ! along x
        real(dp) :: yy(self%nframes*self%nx_patch*self%ny_patch)  ! along y
        real(dp) :: x(3,self%nframes*self%nx_patch*self%ny_patch) ! x,y,t
        real(dp) :: sig(self%nframes*self%nx_patch*self%ny_patch)
        real(dp) :: v(MODELSZ,MODELSZ), w(MODELSZ), chisq, dsq, rx, ry, pcx, pcy
        integer  :: idx, iframe, i, j
        if( ref_frame < 1 .or. ref_frame > self%nframes ) THROW_HARD('Reference frame is out of range')
        if( self%npatch <= 0 ) THROW_HARD('Motion model contains no patch data')
        if( .not.allocated(self%patch_coords) ) THROW_HARD('Motion model patch coordinates are absent')
        if( .not.allocated(self%local_offsets_x) ) THROW_HARD('Motion model local x offsets are absent')
        if( .not.allocated(self%local_offsets_y) ) THROW_HARD('Motion model local y offsets are absent')
        if( self%npatch /= self%nx_patch*self%ny_patch ) THROW_HARD('Inconsistent motion model patch dimensions')
        pcx = pix2polycoords(cx, real(self%ldim_movie(1)-1,dp))
        pcy = pix2polycoords(cy, real(self%ldim_movie(2)-1,dp))
        ! format data
        idx = 0
        do iframe = 1, self%nframes
            do i = 1, self%nx_patch
                do j = 1, self%ny_patch
                    idx = idx+1
                    yx(idx)  = real(self%local_offsets_x(iframe,i,j) - self%local_offsets_x(ref_frame,i,j),dp)
                    yy(idx)  = real(self%local_offsets_y(iframe,i,j) - self%local_offsets_y(ref_frame,i,j),dp)
                    rx       = pix2polycoords(real(self%patch_coords(i,j,1),dp), real(self%ldim_movie(1)-1,dp))
                    ry       = pix2polycoords(real(self%patch_coords(i,j,2),dp), real(self%ldim_movie(2)-1,dp))
                    x(1,idx) = rx
                    x(2,idx) = ry
                    x(3,idx) = real(iframe-ref_frame,dp)
                    ! weight: exponential squared distance from patch center to pixel (pcx/y)
                    dsq      = (rx-pcx)**2 + (ry-pcy)**2
                    sig(idx) = exp(0.5*dsq)
                end do
            end do
        end do
        px = 0.d0
        py = 0.d0
        call svd_multifit(x, yx, sig, px, v, w, chisq, patch_poly)
        call svd_multifit(x, yy, sig, py, v, w, chisq, patch_poly)
    end subroutine refit_weighted_polynomial

    ! I/O

    subroutine write( self, star_fname, bin_fname, patch_accepted )
        class(motion_model), intent(inout) :: self
        class(string),       intent(in)    :: star_fname, bin_fname
        logical,             intent(in)    :: patch_accepted
        self%patch_accepted = patch_accepted
        call self%write_doc(star_fname)
        call self%write_bin(bin_fname)
    end subroutine write

    ! The STAR file: the drift from the first frame and the coefficients, in native pixels as the model holds
    ! them. Its one binning is the nominal ratio of the two samplings and is applied to no number
    subroutine write_doc( self, star_fname )
        use simple_starfile_wrappers
        class(motion_model), intent(inout) :: self
        class(string),       intent(in)    :: star_fname
        real(dp), allocatable :: poly_coeffs(:)
        type(starfile_table_type) :: table
        real(dp)                  :: shift(2)
        integer                   :: i,iframe, ncoeffs, ndeadpixels, motion_model_version
        logical                   :: l_outliers, l_gain
        l_outliers = allocated(self%outlier_coords)
        l_gain = .not.self%gain%is_blank()
        motion_model_version = merge(1, 0, self%patch_accepted) ! 0: stage drift; 1: stage drift + local
        if( motion_model_version == 1 )then
            ncoeffs = 2*MODELSZ
            allocate(poly_coeffs(ncoeffs))
            poly_coeffs(        1:MODELSZ) = self%model_coeffs_x(1:MODELSZ)
            poly_coeffs(MODELSZ+1:ncoeffs) = self%model_coeffs_y(1:MODELSZ)
        endif
        call starfile_table__new(table)
        call starfile_table__open_ofile(table, star_fname%to_char())
        call starfile_table__addObject(table)
        call starfile_table__setIsList(table, .true.)
        call starfile_table__setname(table, 'general')
        call starfile_table__setValue_int(table,    EMDL_IMAGE_SIZE_X,                   self%ldim_movie(1))
        call starfile_table__setValue_int(table,    EMDL_IMAGE_SIZE_Y,                   self%ldim_movie(2))
        call starfile_table__setValue_int(table,    EMDL_IMAGE_SIZE_Z,                   self%total_nframes)
        call starfile_table__setValue_string(table, EMDL_MICROGRAPH_MOVIE_NAME,          self%movie%to_char())
        if( l_gain )then
            call starfile_table__setValue_string(table, EMDL_MICROGRAPH_GAIN_NAME,       self%gain%to_char())
        endif
        call starfile_table__setValue_double(table, EMDL_MICROGRAPH_BINNING,             real(self%smpd/self%smpd_movie,dp))
        call starfile_table__setValue_double(table, EMDL_MICROGRAPH_ORIGINAL_PIXEL_SIZE, real(self%smpd_movie,dp))
        if( self%eer )then
            call starfile_table__setValue_double(table, EMDL_MICROGRAPH_DOSE_RATE,       real(self%target_dose_per_frame, dp))
        else
            call starfile_table__setValue_double(table, EMDL_MICROGRAPH_DOSE_RATE,       real(self%dose_per_frame, dp))
        endif
        call starfile_table__setValue_double(table, EMDL_MICROGRAPH_PRE_EXPOSURE,        0.d0)
        call starfile_table__setValue_double(table, EMDL_CTF_VOLTAGE,                    real(self%voltage, dp))
        call starfile_table__setValue_int(table,    EMDL_MICROGRAPH_START_FRAME,         1)
        if( self%eer )then
            call starfile_table__setValue_int(table, EMDL_MICROGRAPH_EER_UPSAMPLING,     self%eer_upsampling)
            call starfile_table__setValue_int(table, EMDL_MICROGRAPH_EER_GROUPING,       self%eer_fraction)
        endif
        call starfile_table__setValue_int(table, EMDL_MICROGRAPH_MOTION_MODEL_VERSION,   motion_model_version)
        call starfile_table__write_ofile(table)
        ! stage drift
        call starfile_table__clear(table)
        call starfile_table__setIsList(table, .false.)
        call starfile_table__setName(table, "global_shift")
        do iframe = 1, self%total_nframes
            call starfile_table__addObject(table)
            call starfile_table__setValue_int(table,    EMDL_MICROGRAPH_FRAME_NUMBER, iframe)
            if( iframe <= self%nframes )then
                shift(1) = real(self%drift_offsets_x(iframe)-self%drift_offsets_x(1), dp)
                shift(2) = real(self%drift_offsets_y(iframe)-self%drift_offsets_y(1), dp)
                call starfile_table__setValue_double(table, EMDL_MICROGRAPH_SHIFT_X, shift(1))
                call starfile_table__setValue_double(table, EMDL_MICROGRAPH_SHIFT_Y, shift(2))
                if(allocated(self%frameweights)) then
                    call starfile_table__setValue_double(table, SMPL_MOVIE_FRAME_WEIGHT, real(self%frameweights(iframe),dp))
                endif
            else
                call starfile_table__setValue_double(table, EMDL_MICROGRAPH_SHIFT_X, -9999.0d0)
                call starfile_table__setValue_double(table, EMDL_MICROGRAPH_SHIFT_Y, -9999.0d0)
                call starfile_table__setValue_double(table, SMPL_MOVIE_FRAME_WEIGHT, 0d0)
            endif
        enddo
        call starfile_table__write_ofile(table)
        if( motion_model_version == 1 )then
            ! local motion model
            call starfile_table__clear(table)
            call starfile_table__setIsList(table, .false.)
            call starfile_table__setName(table, "local_motion_model")
            do iframe = 1, ncoeffs
                call starfile_table__addObject(table)
                call starfile_table__setValue_int(table,    EMDL_MICROGRAPH_MOTION_COEFFS_IDX, iframe-1)
                call starfile_table__setValue_double(table, EMDL_MICROGRAPH_MOTION_COEFF,      poly_coeffs(iframe))
            end do
            call starfile_table__write_ofile(table)
        endif
        ! Defects & hot pixels 0-based coordinates
        if( l_outliers )then
            call starfile_table__clear(table)
            call starfile_table__setIsList(table, .false.)
            call starfile_table__setName(table,   'hot_pixels')
            ndeadpixels = size(self%outlier_coords,dim=2)
            do i = 1, ndeadpixels
                call starfile_table__addObject(table)
                call starfile_table__setValue_double(table, EMDL_IMAGE_COORD_X, real(self%outlier_coords(1,i)-1,dp))
                call starfile_table__setValue_double(table, EMDL_IMAGE_COORD_y, real(self%outlier_coords(2,i)-1,dp))
            end do
            call starfile_table__write_ofile(table)
        endif
        call starfile_table__close_ofile(table)
        call starfile_table__delete(table)
    end subroutine write_doc

    subroutine write_bin( self, bin_fname )
        class(motion_model), intent(inout) :: self
        class(string),       intent(in)    :: bin_fname
        integer(int8) :: flag
        integer       :: funit, ios, stored_file_version, stored_model_version, noutliers
        open(newunit=funit, file=bin_fname%to_char(), access='stream', form='unformatted', &
            &status='replace', action='write', iostat=ios)
        if( ios /= 0 ) THROW_HARD('cannot open motion model binary file for writing')
        stored_file_version = FILE_VERSION
        stored_model_version = MODEL_VERSION
        noutliers = 0
        if( allocated(self%outlier_coords) ) noutliers = size(self%outlier_coords, dim=2)
        self%file_name = bin_fname
        write(funit) stored_file_version, stored_model_version
        call write_string(funit, self%movie)
        call write_string(funit, self%gain)
        call write_string(funit, string(trim(self%flipgain)))
        write(funit) self%smpd_movie, self%ldim_movie, self%ldim_padded, self%ldim_out, self%ldim_mic, self%ldim_work, self%smpd
        write(funit) self%nframes, self%total_nframes
        write(funit) self%voltage, self%dose_per_frame, self%target_dose_per_frame,&
            &self%total_dose, self%accumulated_dose
        write(funit) self%rmsd_fit, self%fixed_frame
        flag = merge(1_int8, 0_int8, self%dw);  write(funit) flag
        flag = merge(1_int8, 0_int8, self%eer); write(funit) flag
        flag = merge(1_int8, 0_int8, self%patch_accepted); write(funit) flag
        write(funit) self%eer_fraction, self%eer_upsampling
        if( self%nframes > 0 )then
            write(funit) self%drift_offsets_x, self%drift_offsets_y
            write(funit) self%frameweights
            write(funit) self%npatch, self%nx_patch, self%ny_patch
            if( self%npatch > 0 )then
                write(funit) self%patch_bounds, self%patch_coords
                write(funit) self%model_coeffs_x, self%model_coeffs_y
                write(funit) self%local_offsets_x, self%local_offsets_y
            end if
        endif
        write(funit) noutliers
        if( noutliers > 0 ) write(funit) self%outlier_coords
        close(funit)
    end subroutine write_bin

    subroutine read( self, bin_fname, params )
        class(motion_model),       intent(inout) :: self
        class(string),             intent(in)    :: bin_fname
        class(parameters), target, intent(in)    :: params
        type(string)  :: stored_flipgain
        integer(int8) :: flag
        integer       :: funit, ios, stored_file_version, stored_model_version, noutliers
        call self%kill
        open(newunit=funit, file=bin_fname%to_char(), access='stream', form='unformatted', &
            &status='old', action='read', iostat=ios)
        if( ios /= 0 ) THROW_HARD('cannot open motion model binary file for reading')
        read(funit, iostat=ios) stored_file_version, stored_model_version
        if( ios /= 0 ) THROW_HARD('invalid motion model binary header')
        if( stored_file_version == 1 ) THROW_HARD(VERSION1_REFUSED)
        if( stored_file_version /= FILE_VERSION .or. stored_model_version /= MODEL_VERSION )then
            write(logfhandle,*)'Unsupported motion model binary version: ', stored_file_version, stored_model_version
            write(logfhandle,*)'Expected file version: ', FILE_VERSION, ' Expected model version: ', MODEL_VERSION
            THROW_HARD('unsupported motion model binary version')
        endif
        call read_string(funit, self%movie)
        call read_string(funit, self%gain)
        call read_string(funit, stored_flipgain)
        select case(trim(uppercase(stored_flipgain%to_char())))
            case('NO','X','Y','XY','YX')
                self%flipgain = stored_flipgain%to_char()
            case default
                THROW_HARD('invalid gain flipping mode in motion model binary')
        end select
        call stored_flipgain%kill
        read(funit) self%smpd_movie, self%ldim_movie, self%ldim_padded, self%ldim_out, self%ldim_mic, self%ldim_work, self%smpd
        read(funit) self%nframes, self%total_nframes
        read(funit) self%voltage, self%dose_per_frame, self%target_dose_per_frame,&
            &self%total_dose, self%accumulated_dose
        read(funit) self%rmsd_fit, self%fixed_frame
        read(funit) flag; self%dw  = flag /= 0_int8
        read(funit) flag; self%eer = flag /= 0_int8
        read(funit) flag; self%patch_accepted = flag /= 0_int8
        read(funit) self%eer_fraction, self%eer_upsampling
        if( self%nframes < 0 .or. self%total_nframes < self%nframes ) THROW_HARD('invalid motion model frame dimensions')
        if( any(self%ldim_padded < self%ldim_movie) .or. any(self%ldim_out < 1) .or. any(self%ldim_mic < 1) .or. &
            &any(self%ldim_mic > self%ldim_out) .or. any(self%ldim_work < 1) ) THROW_HARD('invalid motion model sizes')
        if( allocated(self%drift_offsets_x) ) deallocate(self%drift_offsets_x)
        if( allocated(self%drift_offsets_y) ) deallocate(self%drift_offsets_y)
        if( allocated(self%frameweights) ) deallocate(self%frameweights)
        if( allocated(self%patch_bounds) ) deallocate(self%patch_bounds)
        if( allocated(self%patch_coords) ) deallocate(self%patch_coords)
        if( allocated(self%local_offsets_x) ) deallocate(self%local_offsets_x)
        if( allocated(self%local_offsets_y) ) deallocate(self%local_offsets_y)
        if( allocated(self%outlier_coords) ) deallocate(self%outlier_coords)
        self%npatch         = 0
        self%nx_patch       = 0
        self%ny_patch       = 0
        self%model_coeffs_x = 0.0d0
        self%model_coeffs_y = 0.0d0
        if( self%nframes > 0 )then
            allocate(self%drift_offsets_x(self%nframes), self%drift_offsets_y(self%nframes))
            allocate(self%frameweights(self%nframes))
            read(funit) self%drift_offsets_x, self%drift_offsets_y
            read(funit) self%frameweights
            read(funit) self%npatch, self%nx_patch, self%ny_patch
            if( self%npatch < 0 .or. self%nx_patch < 0 .or. self%ny_patch < 0 )then
                THROW_HARD('invalid motion model patch dimensions')
            endif
            if( self%npatch /= self%nx_patch * self%ny_patch ) THROW_HARD('inconsistent motion model patch dimensions')
            if( self%npatch > 0 )then
                allocate(self%patch_bounds(self%nx_patch, self%ny_patch, 2, 2))
                allocate(self%patch_coords(self%nx_patch, self%ny_patch, 2))
                allocate(self%local_offsets_x(self%nframes, self%nx_patch, self%ny_patch))
                allocate(self%local_offsets_y(self%nframes, self%nx_patch, self%ny_patch))
                read(funit) self%patch_bounds, self%patch_coords
                read(funit) self%model_coeffs_x, self%model_coeffs_y
                read(funit) self%local_offsets_x, self%local_offsets_y
            endif
        endif
        read(funit) noutliers
        if( noutliers < 0 ) THROW_HARD('invalid motion model outlier dimensions')
        if( noutliers > 0 ) allocate(self%outlier_coords(2, noutliers))
        if( noutliers > 0 ) read(funit) self%outlier_coords
        close(funit)
        self%file_name = bin_fname
        self%p_ptr => params
        self%exists = .true.
    end subroutine read

    subroutine display( self )
        class(motion_model), intent(in) :: self
        integer :: i, j
        write(logfhandle,'(a)') '>>> MOTION MODEL:'
        write(logfhandle,'(a25,1x,i0)')      'model size:', MODELSZ
        write(logfhandle,'(a25,1x,l1)')      'parameters associated:', associated(self%p_ptr)
        write(logfhandle,'(a25,1x,a)')       'file name:', trim(self%file_name%to_char())
        write(logfhandle,'(a25,1x,a)')       'movie:', trim(self%movie%to_char())
        write(logfhandle,'(a25,1x,a)')       'gain:', trim(self%gain%to_char())
        write(logfhandle,'(a25,1x,a)')       'gain flipping:', trim(self%flipgain)
        write(logfhandle,'(a25,1x,es15.7)')  'movie sampling:', self%smpd_movie
        write(logfhandle,'(a25,2(1x,i0))')   'movie dimensions:', self%ldim_movie
        write(logfhandle,'(a25,2(1x,i0))')   'padded dimensions:', self%ldim_padded
        write(logfhandle,'(a25,2(1x,i0))')   'work dimensions:', self%ldim_work
        write(logfhandle,'(a25,2(1x,i0))')   'output dimensions:', self%ldim_out
        write(logfhandle,'(a25,2(1x,i0))')   'micrograph dimensions:', self%ldim_mic
        write(logfhandle,'(a25,1x,es15.7)')  'micrograph sampling:', self%smpd
        write(logfhandle,'(a25,1x,i0)')      'frames:', self%nframes
        write(logfhandle,'(a25,1x,i0)')      'total frames:', self%total_nframes
        write(logfhandle,'(a25,1x,es15.7)')  'voltage:', self%voltage
        write(logfhandle,'(a25,1x,es15.7)')  'dose per frame:', self%dose_per_frame
        write(logfhandle,'(a25,1x,es15.7)')  'total dose:', self%total_dose
        write(logfhandle,'(a25,1x,es15.7)')  'accumulated dose:', self%accumulated_dose
        write(logfhandle,'(a25,1x,l1)')      'dose weighted:', self%dw
        write(logfhandle,'(a25,1x,l1)')      'EER:', self%eer
        write(logfhandle,'(a25,1x,i0)')      'EER fraction:', self%eer_fraction
        write(logfhandle,'(a25,1x,i0)')      'patches:', self%npatch
        write(logfhandle,'(a25,1x,i0)')      'X patches:', self%nx_patch
        write(logfhandle,'(a25,1x,i0)')      'Y patches:', self%ny_patch
        write(logfhandle,'(a25,2(1x,es15.7))') 'fit RMSD:', self%rmsd_fit
        write(logfhandle,'(a25,1x,i0)')      'fixed frame:', self%fixed_frame
        if( allocated(self%drift_offsets_x) .and. allocated(self%drift_offsets_y) .and.&
            &allocated(self%frameweights) )then
            write(logfhandle,'(a)') '  frame  drift_offsets_x  drift_offsets_y  frameweight'
            do i = 1,self%nframes
                write(logfhandle,'(4x,i0,3(2x,es15.7))') i, self%drift_offsets_x(i),&
                    &self%drift_offsets_y(i), self%frameweights(i)
            enddo
        else
            write(logfhandle,'(a,3(1x,l1))') '  frame arrays allocated (X, Y, weight):',&
                &allocated(self%drift_offsets_x), allocated(self%drift_offsets_y), allocated(self%frameweights)
        endif
        if( allocated(self%patch_bounds) .and. allocated(self%patch_coords) )then
            write(logfhandle,'(a,4(1x,i0),a,3(1x,i0),a)') '  patch shapes (bounds:', shape(self%patch_bounds),&
                &'; coords:', shape(self%patch_coords), ')'
            write(logfhandle,'(a)') '  patch X Y  bounds (X1 X2 Y1 Y2)  coords (X Y)'
            do j = 1,size(self%patch_bounds,2)
                do i = 1,size(self%patch_bounds,1)
                    write(logfhandle,'(4x,2(i0,1x),6(es15.7,1x))') i, j,&
                        &self%patch_bounds(i,j,1,1), self%patch_bounds(i,j,1,2),&
                        &self%patch_bounds(i,j,2,1), self%patch_bounds(i,j,2,2),&
                        &self%patch_coords(i,j,1), self%patch_coords(i,j,2)
                enddo
            enddo
        else
            write(logfhandle,'(a,2(1x,l1))') '  patch arrays allocated (bounds, coords):',&
                &allocated(self%patch_bounds), allocated(self%patch_coords)
        endif
        write(logfhandle,'(a)') '  model coefficients (X, Y):'
        do i = 1,MODELSZ
            write(logfhandle,'(4x,i0,2(2x,es23.15))') i, self%model_coeffs_x(i), self%model_coeffs_y(i)
        enddo
    end subroutine display

    ! Destructor

    subroutine kill( self )
        class(motion_model), intent(inout) :: self
        if( self%exists )then
            if( allocated(self%drift_offsets_x) ) deallocate(self%drift_offsets_x)
            if( allocated(self%drift_offsets_y) ) deallocate(self%drift_offsets_y)
            if( allocated(self%frameweights) ) deallocate(self%frameweights)
            if( allocated(self%local_offsets_x) ) deallocate(self%local_offsets_x)
            if( allocated(self%local_offsets_y) ) deallocate(self%local_offsets_y)
            if( allocated(self%patch_coords) ) deallocate(self%patch_coords)
            if( allocated(self%patch_bounds) ) deallocate(self%patch_bounds)
            self%model_coeffs_x = 0.0d0; self%model_coeffs_y = 0.0d0
            call self%file_name%kill
            call self%movie%kill
            call self%gain%kill
            self%smpd_movie       = 0.
            self%ldim_movie       = 0
            self%smpd             = 0.
            self%ldim_padded      = 0
            self%ldim_out         = 0
            self%ldim_mic         = 0
            self%ldim_work        = 0
            self%nframes          = 0
            self%total_nframes    = 0
            self%dose_per_frame   = 0.
            self%target_dose_per_frame = 0.
            self%total_dose       = 0.
            self%accumulated_dose = 0.
            self%npatch           = 0
            self%nx_patch         = 0
            self%ny_patch         = 0
            self%fixed_frame      = 0
            self%rmsd_fit         = 0.
            self%patch_accepted   = .true.
            if( allocated(self%outlier_coords) ) deallocate(self%outlier_coords)
            nullify(self%p_ptr)
        endif
        self%flipgain = 'no'
        self%exists = .false.
    end subroutine kill

    ! PRIVATE TYPE UNBOUND HELPERS

    subroutine write_string(funit, value)
        integer,       intent(in) :: funit
        class(string), intent(in) :: value
        character(len=:), allocatable :: text
        integer(int32) :: n
        text = value%to_char()
        n = len(text)
        write(funit) n
        if( n > 0 ) write(funit) text
    end subroutine write_string

    subroutine read_string(funit, value)
        integer,       intent(in)    :: funit
        class(string), intent(inout) :: value
        character(len=:), allocatable :: text
        integer(int32) :: n
        read(funit) n
        if( n < 0 ) THROW_HARD('invalid motion model string length')
        if( n > 0 )then
            allocate(character(len=n) :: text)
            read(funit) text
            value = text
        else
            value = ''
        endif
    end subroutine read_string

end module simple_motion_model
