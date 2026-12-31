!@descr: iterator for motion_correct
module simple_motion_correct_iter
use simple_core_module_api
use simple_image,          only: image
use simple_cmdline,        only: cmdline
use simple_parameters,     only: parameters
use simple_stackops,       only: frameavg_stack
use simple_motion_correct, only: motion_correct_mic2spec
use simple_movie_stack,    only: movie_stack
implicit none

public :: motion_correct_iter
private
#include "simple_local_flags.inc"

real,             parameter :: PATCH_FIT_THRESHOLD = 4.0 ! of the patch fit's residual on an axis, in the micrograph's pixels
real,             parameter :: SMPD4VIZ_NANO       = 0.9
character(len=*), parameter :: speckind            = 'sqrt'

type :: motion_correct_iter
    private
    ! these image objects are part of the instance to avoid excessive memory re-allocations
    type(image)                     :: moviesum, moviesum_corrected
    type(image)                     :: moviesum_ctf, pspec_sum, pspec_ctf, img_jpg
    type(image)                     :: pspec_half_n_half, thumbnail
    ! these strings are part of the instance for reporting purposes
    type(string)                    :: moviename, moviename_intg
    type(string)                    :: moviename_forctf, moviename_thumb
    ! the movie being corrected, from its reading to its sums
    class(movie_stack), allocatable :: movie
  contains
    procedure :: iterate
    procedure :: get_moviename
end type motion_correct_iter

contains

    subroutine iterate( self, params, cline, ctfvars, orientation, fbody, frame_counter, moviename, dir_out, gainref_fname, tseries )
        class(motion_correct_iter), intent(inout) :: self
        class(parameters),          intent(inout) :: params
        class(cmdline),             intent(inout) :: cline
        type(ctfparams),            intent(inout) :: ctfvars
        class(ori),                 intent(inout) :: orientation
        integer,                    intent(inout) :: frame_counter
        class(string),              intent(in)    :: moviename, fbody, dir_out
        class(string),    optional, intent(in)    :: gainref_fname
        character(len=*), optional, intent(in)    :: tseries
        type(string)            :: fbody_here, ext, star_fname, model_fname, shift_fname
        real                    :: goodnessoffit(2), scale, bfac_here, bid, fit_threshold
        integer                 :: ldim(3), ldim_thumb(3), nxpatch, nypatch
        integer(timer_int_kind) :: t_tot, t
        real(dp)                :: rt_setup, rt_spectra, rt_docs, rt_write, rt_thumb, rt_release
        logical                 :: patch_success, l_tseries, with_patches
        if( L_BENCH_GLOB ) t_tot = tic()
        patch_success = .false.
        l_tseries     = .false.
        if( present(tseries) ) l_tseries = tseries.eq.'yes'
        ! check, increment counter & print
        if( .not. file_exists(moviename) )then
            write(logfhandle,*) 'inputted movie stack does not exist: ', moviename%to_char()
        endif
        ! sanity check
        if( fname2format(moviename) .eq. 'K' )then
            ! eer movie
            if( (.not.params%l_dose_weight) .and. (.not.cline%defined('eer_fraction')) )then
                THROW_HARD('EER_FRACTION must be defined when TOTAL_DOSE is absent!')
            endif
        endif
        ! make filenames
        fbody_here = basename(moviename)
        ext        = fname2ext(fbody_here)
        if( l_tseries )then
            fbody_here = fbody
        else if( fbody.ne.'' )then
            fbody_here = get_fbody(fbody_here, ext)
            fbody_here = fbody%to_char()//'_'//fbody_here%to_char()
        else
            fbody_here = get_fbody(fbody_here, ext)
        endif
        ! shifts & star output
        shift_fname = dir_out%to_char()//fbody_here%to_char()//'_shifts.eps'
        star_fname  = dir_out%to_char()//fbody_here%to_char()//STAR_EXT
        model_fname = dir_out%to_char()//fbody_here%to_char()//'.mmodel'
        ! isotropic ones
        self%moviename_intg   = dir_out%to_char()//fbody_here%to_char()//INTGMOV_SUFFIX//MRC_EXT
        self%moviename_forctf = dir_out%to_char()//fbody_here%to_char()//FORCTF_SUFFIX//MRC_EXT
        self%moviename_thumb  = dir_out%to_char()//fbody_here%to_char()//THUMBNAIL_SUFFIX//JPG_EXT
        ! averages frames as a pre-processing step (Falcon 3 with long exposures)
        if( params%nframesgrp > 0 )then
            ! the grouped movie is temporary, and a movie row would record it as the movie
            if( .not. l_tseries ) THROW_HARD('nframesgrp is for time series only; motion_correct_iter')
            self%moviename = 'tmpnframesgrpmovie'//MRC_EXT
            call frameavg_stack(moviename, self%moviename, params%nframesgrp, ctfvars%smpd)
        else
            self%moviename = moviename
        endif
        ! determines whether to perform patch-based step & patch size
        call calc_npatches(params, self%moviename, ctfvars%smpd, cline, orientation)
        with_patches = (params%mcpatch.eq.'yes') .and. (params%nxpatch*params%nypatch > 1)
        bid = 0.0
        ! ALIGNMENT
        if( trim(params%algorithm) .eq. 'iso' ) with_patches = .false.
        ! b-factors for alignment
        bfac_here = -1.
        if( cline%defined('bfac') ) bfac_here = params%bfac
        ! check, increment counter & print
        write(logfhandle,'(a,1x,a)') '>>> PROCESSING MOVIE:', moviename%to_char()
        if( L_BENCH_GLOB ) rt_setup = toc(t_tot)
        ! read and reduce the movie, then align its frames as a whole
        if( .not. allocated(self%movie) ) allocate(self%movie)
        call self%movie%new(params, self%moviename, ctfvars%smpd, ctfvars%kv, gainref=gainref_fname)
        call self%movie%plain_sum(self%moviesum)
        call self%movie%align(bfac_here)
        ! report the sampling distance of the possibly scaled movies
        ctfvars%smpd = self%movie%get_smpd()
        if( L_BENCH_GLOB ) t = tic()
        call motion_correct_mic2spec(self%moviesum, GUI_PSPECSZ, speckind, LP_PSPEC_BACKGR_SUBTR, self%pspec_sum)
        call self%moviesum%kill
        if( L_BENCH_GLOB ) rt_spectra = toc(t)
        ! shifts frames accordingly
        call self%movie%shift_frames
        ! Patch based approach
        if( with_patches ) then
            select case(trim(params%mcconvention))
                case('first','relion')
                    ! Preserve the first-frame convention's existing acceptance threshold.
                    ! The free patch offsets let the fit use any frame as its origin.
                    fit_threshold = PATCH_FIT_THRESHOLD + 1.0
                case DEFAULT
                    fit_threshold = PATCH_FIT_THRESHOLD
            end select
            nxpatch = params%nxpatch
            nypatch = params%nypatch
            call self%movie%align_patches(bfac_here, [nxpatch, nypatch], shift_fname, goodnessoffit)
            if( trim(params%mcpatch_thres).eq.'no' )then
                patch_success = .true. ! always accept patch solution
                if( any(goodnessoffit >= fit_threshold) )then
                    THROW_WARN('Polynomial fitting to patch-determined shifts was unsatisfactory. The patch-based correction will however be used')
                endif
            else
                patch_success = all(goodnessoffit < fit_threshold)
                if( patch_success )then
                    ! First pass of BIM correction was successful
                else
                    THROW_WARN('Polynomial fitting to patch-determined shifts was unsatisfactory. Retrying with less patches')
                    nxpatch = max(1,nint(real(nxpatch)/2.))
                    nypatch = max(1,nint(real(nypatch)/2.))
                    if( nxpatch * nypatch >= 2 )then
                        shift_fname = dir_out%to_char()//fbody_here%to_char()//'_shifts.eps'
                        call self%movie%align_patches(bfac_here, [nxpatch, nypatch], shift_fname, goodnessoffit)
                        patch_success = all(goodnessoffit < fit_threshold)
                    endif
                endif
            endif
            ! generate sums
            if( patch_success )then
                call self%movie%sum_warped(self%moviesum_corrected, self%moviesum_ctf)
            else
                call self%movie%sum_shifted(self%moviesum_corrected, self%moviesum_ctf)
                THROW_WARN('Polynomial fitting to patch-determined shifts was unsatisfactory. Stage-drift correction will be used')
            endif
            call orientation%set('gofx',goodnessoffit(1))
            call orientation%set('gofy',goodnessoffit(2))
        else
            call self%movie%sum_shifted(self%moviesum_corrected, self%moviesum_ctf)
        endif
        ! STAR & model output
        if( L_BENCH_GLOB ) t = tic()
        if( .not. l_tseries )then
            call self%movie%write_model(star_fname, model_fname, patch_success)
            if( patch_success ) bid = self%movie%get_patch_bid()
        endif
        if( L_BENCH_GLOB )then
            rt_docs = toc(t)
            t = tic()
        endif
        ! generate power-spectra
        call motion_correct_mic2spec(self%moviesum_ctf, GUI_PSPECSZ, speckind, LP_PSPEC_BACKGR_SUBTR, self%pspec_ctf)
        call self%pspec_sum%before_after(self%pspec_ctf, self%pspec_half_n_half)
        if( l_tseries )then
            call self%pspec_half_n_half%scale_pspec4viz(rsmpd4viz=max(SMPD4VIZ_NANO,2.*ctfvars%smpd))
        else
            call self%pspec_half_n_half%scale_pspec4viz
        endif
        call self%pspec_sum%kill
        call self%pspec_ctf%kill
        if( L_BENCH_GLOB )then
            rt_spectra = rt_spectra + toc(t)
            t = tic()
        endif
        ! write output
        call self%moviesum_corrected%write(self%moviename_intg)
        if( .not. l_tseries ) call self%moviesum_ctf%write(self%moviename_forctf)
        call self%moviesum_ctf%kill
        if( L_BENCH_GLOB )then
            rt_write = toc(t)
            t = tic()
        endif
        ! generate thumbnail
        ldim            = self%moviesum_corrected%get_ldim()
        scale           = real(GUI_PSPECSZ)/maxval(ldim(1:2))
        ldim_thumb(1:2) = round2even(real(ldim(1:2))*scale)
        ldim_thumb(3)   = 1
        call orientation%set('smpd', ctfvars%smpd)
        call orientation%set('xdim', real(ldim(1)))
        call orientation%set('ydim', real(ldim(2)))
        call self%thumbnail%new(ldim_thumb, ctfvars%smpd)
        call self%moviesum_corrected%fft()
        call self%moviesum_corrected%clip(self%thumbnail)
        call self%thumbnail%ifft()
        call self%moviesum_corrected%kill
        ! jpeg output
        call self%pspec_half_n_half%collage(self%thumbnail, self%img_jpg)
        call self%img_jpg%write_jpg(self%moviename_thumb, norm=.true., quality=92)
        call self%pspec_half_n_half%kill
        call self%thumbnail%kill
        call self%img_jpg%kill
        if( L_BENCH_GLOB ) rt_thumb = toc(t)
        ! report to ori object
        if( .not. l_tseries )then
            call orientation%set('movie',       simple_abspath(self%moviename))
            call orientation%set('forctf',      simple_abspath(self%moviename_forctf))
            call orientation%set('mc_starfile', simple_abspath(star_fname))
            call orientation%set('mcmodel',     simple_abspath(model_fname))
            call orientation%set('mcconvention', trim(params%mcconvention))
            call orientation%set('bid',         bid)
        endif
        call orientation%set('intg',    simple_abspath(self%moviename_intg))
        call orientation%set('thumb',   simple_abspath(self%moviename_thumb))
        call orientation%set('imgkind', 'mic')
        if( with_patches ) call orientation%set('mceps', simple_abspath(shift_fname))
        if( L_BENCH_GLOB ) t = tic()
        call self%movie%kill
        if( L_BENCH_GLOB ) rt_release = toc(t)
        ! a window of a time series is not a movie: no record
        if( L_BENCH_GLOB .and. .not. l_tseries ) call write_bench
        deallocate(self%movie)
        call fbody_here%kill
        call ext%kill
        call star_fname%kill
        call model_fname%kill
        call shift_fname%kill

    contains

        subroutine write_bench
            use simple_bench_io, only: open_bench_report, write_process_bench_context, write_bench_total
            character(len=*), parameter :: PREFIX = 'motion_correct'
            type(string) :: fname, fext
            real(dp)     :: rt_tot, rt_steps
            integer      :: fnr
            rt_tot = toc(t_tot)
            fname  = basename(moviename)
            fext   = fname2ext(fname)
            call open_bench_report(fnr, 'MOTION_CORRECT', part=params%part, numlen=params%numlen)
            write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
            write(fnr,'(a,a)') PREFIX//' movie                       : ', fname%to_char()
            write(fnr,'(a,a)') PREFIX//' format                      : ', fext%to_char()
            call self%movie%write_bench_context(fnr, PREFIX)
            write(fnr,'(a,i0,a,i0)') PREFIX//' patches                     : ', params%nxpatch, ' x ', params%nypatch
            write(fnr,'(a,l1)') PREFIX//' patch model accepted        : ', patch_success
            call write_process_bench_context(fnr, PREFIX, params%pid, nthr_glob)
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** TIMINGS (s) ***'
            write(fnr,'(a,1x,f0.3)') PREFIX//' setup                       :', rt_setup
            call self%movie%write_bench_timings(fnr, PREFIX, rt_steps)
            write(fnr,'(a,1x,f0.3)') PREFIX//' power spectra               :', rt_spectra
            write(fnr,'(a,1x,f0.3)') PREFIX//' STAR and motion model files :', rt_docs
            write(fnr,'(a,1x,f0.3)') PREFIX//' micrograph writing          :', rt_write
            write(fnr,'(a,1x,f0.3)') PREFIX//' thumbnail                   :', rt_thumb
            write(fnr,'(a,1x,f0.3)') PREFIX//' frame release               :', rt_release
            call write_bench_total(fnr, PREFIX, &
                &rt_setup + rt_steps + rt_spectra + rt_docs + rt_write + rt_thumb + rt_release, rt_tot)
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** PATCH SEARCH STEPS (s; parts of the patch search above) ***'
            call self%movie%write_bench_patch_steps(fnr, PREFIX)
            call fclose(fnr)
        end subroutine write_bench

    end subroutine iterate

    subroutine calc_npatches( params, moviename, smpd, cline, o )
        class(parameters), intent(inout) :: params
        class(string),     intent(in)    :: moviename
        real,              intent(in)    :: smpd
        class(cmdline),    intent(inout) :: cline
        class(ori),        intent(inout) :: o
        integer :: patchsz(2),pixsz(2),nx,ny
        real    :: physz(2)
        if( trim(params%mcpatch).eq.'yes' )then
            pixsz = nint([o%get('xdim'),o%get('ydim')]) ! micrograph pixel dimensions
            physz = real(pixsz) * smpd ! stage size in Angs
            nx    = max(1, floor(physz(1) / MC_PATCHSZ)) ! # of patches along x
            ny    = max(1, floor(physz(2) / MC_PATCHSZ)) ! # of patches along y
            ! Micrograph scaled pixel dimensions
            pixsz = nint(real(pixsz) * params%scale_movies)
            if( fname2format(moviename) .eq. 'K' ) pixsz = pixsz * params%eer_upsampling
            ! Patch size in pixel
            patchsz(1) = nint(real(pixsz(1)) / real(nx))
            patchsz(2) = nint(real(pixsz(2)) / real(ny))
            ! Minimum patch size
            patchsz(1) = max(patchsz(1), MC_MINPATCHSZ)
            patchsz(2) = max(patchsz(2), MC_MINPATCHSZ)
            ! Effective number of patches
            nx = max(1, floor(real(pixsz(1)) / real(patchsz(1))))
            ny = max(1, floor(real(pixsz(2)) / real(patchsz(2))))
            if( .not.cline%defined('nxpatch') ) params%nxpatch = nx
            if( .not.cline%defined('nypatch') ) params%nypatch = ny
        else
            params%nxpatch = 1
            params%nypatch = 1
        endif
        call o%set('nxpatch', real(params%nxpatch))
        call o%set('nypatch', real(params%nypatch))
    end subroutine calc_npatches

    function get_moviename( self, which ) result( moviename )
        class(motion_correct_iter), intent(in) :: self
        character(len=*),           intent(in) :: which
        type(string) :: moviename
        select case( which )
            case('intg')
                moviename = self%moviename_intg
            case('forctf')
                moviename = self%moviename_forctf
            case('thumb')
                moviename = self%moviename_thumb
            case DEFAULT
                THROW_HARD('unsupported which flag; get_self%moviename')
        end select
    end function get_moviename

end module  simple_motion_correct_iter
