!@descr: the ice of micrographs of one size, flagged on the coarse picking grid by the ice band's score of tiles
module simple_ice_flags
use simple_defs,  only: COSMSKHALFWIDTH, ICE_BAND1
use simple_error, only: simple_exception
use simple_image, only: image
implicit none

public :: ice_flags
private
#include "simple_local_flags.inc"

real,    parameter :: THRESHOLD = 5.
real,    parameter :: SMPD_ICE  = ICE_BAND1/2. - 0.15 ! the tiles' sampling (A)
integer, parameter :: BOX       = 128                 ! a tile's side (pixels)

! the storage of the flags of micrographs of one size and sampling on a grid of one size: the micrograph at the tiles'
! sampling, the tiles' corners, a thread's tile and the scores
type :: ice_flags
    private
    integer                  :: ldim_grid(2) = 0       ! the grid's size
    integer                  :: ldim(3)      = 0       ! the micrograph's at the tiles' sampling (pixels)
    logical                  :: l_band       = .false. ! the micrographs' sampling reaches the ice band
    type(image)              :: img
    type(image), allocatable :: tiles(:)               ! (team)
    integer,     allocatable :: corners(:,:)           ! (2, tiles), in the order the scores add up
    integer,     allocatable :: counts(:,:)            ! the tiles over each pixel
    real,        allocatable :: tile_scores(:), scores(:,:)
    logical                  :: exists = .false.
  contains
    procedure :: new
    procedure :: flag
    procedure :: get_ldim_grid
    procedure :: bytes
    procedure :: kill
end type ice_flags

contains

    ! the storage for micrographs of ldim_raw pixels at sampling smpd_raw (A), flagged on a grid of ldim_grid pixels
    subroutine new( self, ldim_raw, smpd_raw, ldim_grid )
        use simple_math, only: round2even
        !$ use omp_lib,  only: omp_get_max_threads
        class(ice_flags), intent(inout) :: self
        integer,          intent(in)    :: ldim_raw(3), ldim_grid(2)
        real,             intent(in)    :: smpd_raw
        real    :: scale, smpd_grid
        integer :: i, j, itile, ntiles, nbx, nby, nthr
        call self%kill
        self%ldim_grid = ldim_grid
        self%l_band    = smpd_raw <= SMPD_ICE
        self%exists    = .true.
        if( .not. self%l_band ) return
        smpd_grid      = smpd_raw * real(ldim_raw(1)) / real(ldim_grid(1))
        scale          = smpd_grid / SMPD_ICE
        self%ldim(1:2) = round2even(real(ldim_grid) * scale)
        self%ldim(3)   = 1
        call self%img%new(self%ldim, SMPD_ICE)
        ! half-overlapping tiles, then the tiles at the last x along y and the tiles at the last y along x
        nbx = max(0, (self%ldim(1) - BOX/2) / (BOX/2)) ! the tiles along x, as the loops count them
        nby = max(0, (self%ldim(2) - BOX/2) / (BOX/2))
        allocate(self%corners(2, nbx*nby + nby + nbx))
        ntiles = 0
        do i = 1,self%ldim(1)-BOX+1,BOX/2
            do j = 1,self%ldim(2)-BOX+1,BOX/2
                ntiles = ntiles + 1
                self%corners(:,ntiles) = [i, j]
            end do
        end do
        do j = 1,self%ldim(2)-BOX+1,BOX/2
            ntiles = ntiles + 1
            self%corners(:,ntiles) = [self%ldim(1)-BOX+1, j]
        end do
        do i = 1,self%ldim(1)-BOX+1,BOX/2
            ntiles = ntiles + 1
            self%corners(:,ntiles) = [i, self%ldim(2)-BOX+1]
        end do
        allocate(self%tile_scores(ntiles), self%scores(self%ldim(1),self%ldim(2)))
        allocate(self%counts(self%ldim(1),self%ldim(2)), source=0)
        do itile = 1,ntiles
            i = self%corners(1,itile)
            j = self%corners(2,itile)
            self%counts(i:i+BOX-1,j:j+BOX-1) = self%counts(i:i+BOX-1,j:j+BOX-1) + 1
        end do
        nthr = 1
        !$ nthr = omp_get_max_threads()
        call team_tiles(self, nthr)
    end subroutine new

    ! a thread's tile for a team of nthr
    subroutine team_tiles( self, nthr )
        class(ice_flags), intent(inout) :: self
        integer,          intent(in)    :: nthr
        integer :: ithr
        call kill_tiles(self)
        allocate(self%tiles(nthr))
        do ithr = 1,nthr
            call self%tiles(ithr)%new([BOX,BOX,1], SMPD_ICE, wthreads=.false.)
        end do
    end subroutine team_tiles

    subroutine kill_tiles( self )
        class(ice_flags), intent(inout) :: self
        integer :: ithr
        if( .not. allocated(self%tiles) ) return
        do ithr = 1,size(self%tiles)
            call self%tiles(ithr)%kill
        end do
        deallocate(self%tiles)
    end subroutine kill_tiles

    ! mask: .false. also where the micrograph of spectrum spec, of the size and sampling self was made for, holds ice;
    ! a micrograph too coarse for the ice band flags nothing
    subroutine flag( self, spec, mask )
        !$ use omp_lib, only: omp_get_max_threads, omp_get_thread_num
        class(ice_flags), intent(inout) :: self
        class(image),     intent(inout) :: spec
        logical,          intent(inout) :: mask(:,:)
        real    :: radius, scale
        integer :: i, j, ii, jj, itile, ithr, nthr
        logical :: outside
        if( .not. self%exists )                  THROW_HARD('the ice flags are not made; flag')
        if( any(shape(mask) /= self%ldim_grid) ) THROW_HARD('a grid of another size; flag')
        if( .not. spec%is_ft() )                 THROW_HARD('the micrograph is taken as its spectrum; flag')
        if( .not. self%l_band ) return
        call self%img%zero_and_flag_ft
        call spec%clip(self%img)
        call self%img%ifft
        nthr = 1
        !$ nthr = omp_get_max_threads()
        if( size(self%tiles) < nthr ) call team_tiles(self, nthr)
        radius = real(BOX)/2. - COSMSKHALFWIDTH
        call self%tiles(1)%memoize_mask_coords
        !$omp parallel do schedule(static) default(shared) private(itile,ithr,outside) proc_bind(close)
        do itile = 1,size(self%corners,2)
            ithr = 1
            !$ ithr = omp_get_thread_num() + 1
            call self%img%window_slim(self%corners(:,itile) - 1, BOX, self%tiles(ithr), outside)
            call self%tiles(ithr)%mask2D_soft(radius)
            call self%tiles(ithr)%fft
            call self%tiles(ithr)%calc_ice_score(self%tile_scores(itile))
        end do
        !$omp end parallel do
        ! a pixel's score: the mean of its tiles', added in the tiles' order
        self%scores = 0.
        do itile = 1,size(self%corners,2)
            i = self%corners(1,itile)
            j = self%corners(2,itile)
            self%scores(i:i+BOX-1,j:j+BOX-1) = self%scores(i:i+BOX-1,j:j+BOX-1) + self%tile_scores(itile)
        end do
        where( self%counts > 0 ) self%scores = self%scores / real(self%counts)
        scale = real(self%ldim(1)) / real(self%ldim_grid(1))
        do i = 1,self%ldim_grid(1)
            ii = min(self%ldim(1), max(1, nint(scale*real(i))))
            do j = 1,self%ldim_grid(2)
                jj = min(self%ldim(2), max(1, nint(scale*real(j))))
                mask(i,j) = mask(i,j) .and. (self%scores(ii,jj) < THRESHOLD)
            enddo
        enddo
        if( .not.all(mask) )then
            print *,' % ice: ', 100.-100.*count(mask)/real(product(self%ldim_grid))
        endif
    end subroutine flag

    ! the size of the grid the flags are made for, 0 before new
    function get_ldim_grid( self ) result( ldim_grid )
        class(ice_flags), intent(in) :: self
        integer :: ldim_grid(2)
        ldim_grid = self%ldim_grid
    end function get_ldim_grid

    ! the bytes of the arrays held
    function bytes( self ) result( nbytes )
        use, intrinsic :: iso_fortran_env, only: int64
        use simple_imgarr_utils,           only: image_bytes
        class(ice_flags), intent(in) :: self
        integer(int64) :: nbytes
        integer        :: ithr
        nbytes = image_bytes(self%img)
        if( .not. allocated(self%tiles) ) return
        do ithr = 1,size(self%tiles)
            nbytes = nbytes + image_bytes(self%tiles(ithr))
        end do
        nbytes = nbytes + storage_size(self%corners,     int64) / 8 * size(self%corners,     kind=int64)
        nbytes = nbytes + storage_size(self%counts,      int64) / 8 * size(self%counts,      kind=int64)
        nbytes = nbytes + storage_size(self%tile_scores, int64) / 8 * size(self%tile_scores, kind=int64)
        nbytes = nbytes + storage_size(self%scores,      int64) / 8 * size(self%scores,      kind=int64)
    end function bytes

    subroutine kill( self )
        class(ice_flags), intent(inout) :: self
        call self%img%kill
        call kill_tiles(self)
        if( allocated(self%corners) ) deallocate(self%corners, self%counts, self%tile_scores, self%scores)
        self%ldim_grid = 0
        self%ldim      = 0
        self%l_band    = .false.
        self%exists    = .false.
    end subroutine kill

end module simple_ice_flags
