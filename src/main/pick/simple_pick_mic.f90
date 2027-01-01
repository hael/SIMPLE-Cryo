!@descr: the micrograph for picking: read or given in memory, transformed once, handed to a picker at a sampling
module simple_pick_mic
use simple_defs,    only: dp, HP_BACKGR_SUBTR
use simple_error,   only: simple_exception
use simple_imghead, only: find_ldim_nptcls
use simple_image,   only: image
use simple_math,    only: round2even
use simple_string,  only: string
use simple_timer,   only: timer_int_kind, clock_count, clock_seconds_since
implicit none

public :: pick_mic
private
#include "simple_local_flags.inc"

type :: pick_mic
    private
    type(string) :: name              ! the micrograph's file name: it keys the draws and names the records
    type(image)  :: spec              ! its spectrum, made once
    integer      :: ldim(3) = 0       ! its size (pixels)
    real         :: smpd    = 0.      ! its sampling (A a pixel)
    logical      :: l_black = .true.  ! particles black in the micrograph
    logical      :: l_empty = .false. ! a constant image
    logical      :: exists  = .false.
    ! benchmarking (L_BENCH_GLOB): wall seconds of the read, the background, the transform and the resamplings
    real(dp)     :: rt_read = 0._dp, rt_backgr = 0._dp, rt_ft = 0._dp, rt_resample = 0._dp
  contains
    generic            :: new => new_from_file, new_from_image
    procedure, private :: new_from_file, new_from_image, prepare
    procedure          :: resample
    procedure          :: flag_ice
    procedure          :: get_name
    procedure          :: get_ldim
    procedure          :: get_smpd
    procedure          :: is_empty
    procedure          :: black_particles
    procedure          :: bench_context
    procedure          :: bench_timings
    procedure          :: kill
end type pick_mic

contains

    subroutine new_from_file( self, fname, smpd, pcontrast, backgr )
        class(pick_mic),  intent(inout) :: self
        class(string),    intent(in)    :: fname     ! the micrograph's file
        real,             intent(in)    :: smpd      ! its sampling (A)
        character(len=*), intent(in)    :: pcontrast ! black|white: the particles in the micrograph
        logical,          intent(in)    :: backgr    ! subtract the 400 A background
        integer(timer_int_kind) :: t
        integer                 :: ldim(3), nframes
        call self%kill
        t = clock_count()
        call find_ldim_nptcls(fname, ldim, nframes)
        if( ldim(3) /= 1 .or. nframes /= 1 ) THROW_HARD('Only for 2D images')
        call self%spec%new(ldim, smpd)
        call self%spec%read(fname)
        self%rt_read = clock_seconds_since(t)
        call self%prepare(fname, pcontrast, backgr)
    end subroutine new_from_file

    ! img is the micrograph of fname, already in memory; it stays as given
    subroutine new_from_image( self, img, fname, pcontrast, backgr )
        class(pick_mic),  intent(inout) :: self
        class(image),     intent(in)    :: img
        class(string),    intent(in)    :: fname
        character(len=*), intent(in)    :: pcontrast
        logical,          intent(in)    :: backgr
        integer(timer_int_kind) :: t
        call self%kill
        if( img%is_ft() )      THROW_HARD('the micrograph is taken in real space; new_from_image')
        if( img%is_3d() )      THROW_HARD('Only for 2D images')
        t = clock_count()
        call self%spec%new(img%get_ldim(), img%get_smpd())
        call self%spec%copy_fast(img)
        self%rt_read = clock_seconds_since(t)
        call self%prepare(fname, pcontrast, backgr)
    end subroutine new_from_image

    ! the micrograph in self%spec, in real space: its contrast noted and its background subtracted, then its one
    ! forward transform
    subroutine prepare( self, fname, pcontrast, backgr )
        class(pick_mic),  intent(inout) :: self
        class(string),    intent(in)    :: fname
        character(len=*), intent(in)    :: pcontrast
        logical,          intent(in)    :: backgr
        integer(timer_int_kind) :: t
        select case(trim(pcontrast))
            case('black')
                self%l_black = .true.
            case('white')
                self%l_black = .false.
            case DEFAULT
                THROW_HARD('uknown pcontrast parameter, use (black|white)')
        end select
        self%name = fname
        self%ldim = self%spec%get_ldim()
        self%smpd = self%spec%get_smpd()
        t = clock_count()
        self%l_empty = self%spec%is_empty()
        self%rt_read = self%rt_read + clock_seconds_since(t)
        t = clock_count()
        if( backgr ) call self%spec%subtract_background(HP_BACKGR_SUBTR)
        self%rt_backgr = clock_seconds_since(t)
        t = clock_count()
        call self%spec%fft
        self%rt_ft  = clock_seconds_since(t)
        self%exists = .true.
    end subroutine prepare

    ! img: the micrograph at sampling smpd (a Fourier crop) in real space, particles white, its values times the
    ! micrograph's pixel count as the pickers' filters and thresholds take them
    subroutine resample( self, smpd, img )
        class(pick_mic), intent(inout) :: self
        real,            intent(in)    :: smpd ! A a pixel, at least the micrograph's
        class(image),    intent(inout) :: img
        integer(timer_int_kind) :: t
        integer                 :: ldim(3)
        real                    :: scale
        if( .not. self%exists ) THROW_HARD('no micrograph; resample')
        t       = clock_count()
        scale   = self%smpd / smpd
        ldim(1) = round2even(real(self%ldim(1)) * scale)
        ldim(2) = round2even(real(self%ldim(2)) * scale)
        ldim(3) = 1
        if( any(ldim(1:2) > self%ldim(1:2)) ) THROW_HARD('a sampling finer than the micrograph; resample')
        call img%new(ldim, smpd)
        call img%set_ft(.true.)
        call self%spec%clip(img)
        if( self%l_black ) call img%mul(-1.)
        call img%mul(real(product(self%ldim)))
        call img%ifft
        self%rt_resample = self%rt_resample + clock_seconds_since(t)
    end subroutine resample

    ! flags in mask (the coarse picking grid's) the tiles that hold ice, from the spectrum: no transform of the
    ! whole micrograph
    subroutine flag_ice( self, mask )
        use simple_micproc, only: flag_ice_tiles => flag_ice
        class(pick_mic), intent(inout) :: self
        logical,         intent(inout) :: mask(:,:)
        if( .not. self%exists ) THROW_HARD('no micrograph; flag_ice')
        call flag_ice_tiles(self%spec, mask)
    end subroutine flag_ice

    function get_name( self ) result( name )
        class(pick_mic), intent(in) :: self
        type(string) :: name
        name = self%name
    end function get_name

    function get_ldim( self ) result( ldim )
        class(pick_mic), intent(in) :: self
        integer :: ldim(3)
        ldim = self%ldim
    end function get_ldim

    real function get_smpd( self )
        class(pick_mic), intent(in) :: self
        get_smpd = self%smpd
    end function get_smpd

    logical function is_empty( self )
        class(pick_mic), intent(in) :: self
        is_empty = self%l_empty
    end function is_empty

    logical function black_particles( self )
        class(pick_mic), intent(in) :: self
        black_particles = self%l_black
    end function black_particles

    ! the micrograph's context line of a picker's record: its size
    subroutine bench_context( self, fnr, prefix )
        class(pick_mic),  intent(in) :: self
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        write(fnr,'(a,i0,a,i0)') prefix//' micrograph size             : ', self%ldim(1), ' x ', self%ldim(2)
    end subroutine bench_context

    ! the micrograph's lines of a picker's record: the read, the background, the transform and the resamplings
    subroutine bench_timings( self, fnr, prefix, rt_sum )
        class(pick_mic),  intent(in)  :: self
        integer,          intent(in)  :: fnr
        character(len=*), intent(in)  :: prefix
        real(dp),         intent(out) :: rt_sum
        write(fnr,'(a,1x,f0.3)') prefix//' reading                     :', self%rt_read
        write(fnr,'(a,1x,f0.3)') prefix//' background                  :', self%rt_backgr
        write(fnr,'(a,1x,f0.3)') prefix//' transform                   :', self%rt_ft
        write(fnr,'(a,1x,f0.3)') prefix//' resampling                  :', self%rt_resample
        rt_sum = self%rt_read + self%rt_backgr + self%rt_ft + self%rt_resample
    end subroutine bench_timings

    subroutine kill( self )
        class(pick_mic), intent(inout) :: self
        call self%spec%kill
        call self%name%kill
        self%ldim        = 0
        self%smpd        = 0.
        self%l_black     = .true.
        self%l_empty     = .false.
        self%rt_read     = 0._dp
        self%rt_backgr   = 0._dp
        self%rt_ft       = 0._dp
        self%rt_resample = 0._dp
        self%exists      = .false.
    end subroutine kill

end module simple_pick_mic
