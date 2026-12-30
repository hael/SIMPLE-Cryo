!@descr: unit tests for the movie iterator's decisions on the patch model: accepted, retried on the halved grid, bypassed, and the fall back to the global correction
! Small movies are written and corrected as production corrects them. Where a movie holds signal decides what
! its patches can find: everywhere, only away from the frame's border, or nowhere.
module simple_motion_correct_iter_tester
use simple_string,              only: string
use simple_syslib,              only: file_exists
use simple_type_defs,           only: ctfparams, CORRW_CRIT
use simple_cmdline,             only: cmdline
use simple_ori,                 only: ori
use simple_parameters,          only: parameters
use simple_image,               only: image
use simple_motion_correct_iter, only: motion_correct_iter
use simple_motion_model,        only: motion_model
use simple_test_utils,          only: assert_true, assert_int, set_fixed_seed, enter_fixture, leave_fixture, tests_failed
implicit none
private
public :: run_all_motion_correct_iter_tests

! a movie of NF frames of BOX pixels a side on a grid of GRID patches a side; signal with a border of BORDER
! pixels left empty lies outside the outermost patches of that grid and inside every patch of the halved one
integer, parameter :: BOX = 512, NF = 6, GRID = 6, BORDER = 100
integer, parameter :: SIGNAL_ALL = 1, SIGNAL_INSIDE = 2, SIGNAL_NONE = 3

contains

    subroutine run_all_motion_correct_iter_tests()
        type(string) :: cwd_saved, fixture_root
        integer      :: nfail_before
        write(*,'(A)') '**** running all movie iterator tests ****'
        nfail_before = tests_failed
        call enter_fixture('motion_correct_iter', cwd_saved, fixture_root)
        call test_patch_decisions()
        call test_time_series_window()
        call leave_fixture(cwd_saved, fixture_root, nfail_before)
    end subroutine run_all_motion_correct_iter_tests

    ! a movie of a scene that drifts as one, under noise, with signal where asked
    subroutine write_movie( body, signal )
        character(len=*), intent(in) :: body ! the movie's name without its extension
        integer,          intent(in) :: signal
        type(image)  :: scene, frame, noise
        type(string) :: fname
        real, allocatable :: vals(:,:,:), grain(:,:,:)
        integer :: iframe
        fname = body//'.mrc'
        call scene%new([BOX,BOX,1], 1., wthreads=.false.)
        call frame%new([BOX,BOX,1], 1., wthreads=.false.)
        call noise%new([BOX,BOX,1], 1., wthreads=.false.)
        call scene%gauran(0., 1.)
        call scene%fft
        do iframe = 1,NF
            call frame%zero_and_flag_ft
            call scene%shift2Dserial([0.4*real(iframe), -0.25*real(iframe)], frame)
            call frame%ifft
            vals = frame%get_rmat()
            if( signal == SIGNAL_NONE ) vals = 0.
            if( signal == SIGNAL_INSIDE )then
                vals(:BORDER,:,:)       = 0.
                vals(BOX-BORDER+1:,:,:) = 0.
                vals(:,:BORDER,:)       = 0.
                vals(:,BOX-BORDER+1:,:) = 0.
            endif
            call noise%gauran(0., 1.)
            grain = noise%get_rmat()
            call frame%set_rmat(vals + grain, .false.)
            call frame%write(fname, iframe, del_if_exists=(iframe == 1))
        end do
        call scene%kill
        call frame%kill
        call noise%kill
    end subroutine write_movie

    ! Corrects a movie on GRID x GRID patches and reads its model back: whether the patch model was accepted, on
    ! how many patches a side, the fit's two RMSDs and the row's bid
    subroutine corrected( body, thres, accepted, npatch, gof, bid )
        character(len=*), intent(in)  :: body, thres
        logical,          intent(out) :: accepted
        integer,          intent(out) :: npatch(2)
        real,             intent(out) :: gof(2), bid
        class(parameters),          allocatable, target :: params
        class(motion_correct_iter), allocatable         :: iter
        class(motion_model),        allocatable         :: model
        type(cmdline)   :: cline
        type(ctfparams) :: ctfvars
        type(ori)       :: o
        type(string)    :: fbody, dir_out, movie
        integer         :: frame_counter
        allocate(params, iter, model)
        params%scale_movies   = 1.
        params%hp             = 60.
        params%lpstart        = 8.
        params%lpstop         = 5.
        params%trs            = 16.
        params%wcrit_enum     = CORRW_CRIT
        params%eer_upsampling = 1
        params%mcpatch        = 'yes'
        params%mcpatch_thres  = thres
        params%mcconvention   = 'simple'
        params%nxpatch        = GRID
        params%nypatch        = GRID
        call cline%set('nxpatch', GRID)
        call cline%set('nypatch', GRID)
        ctfvars%smpd = 1.
        ctfvars%kv   = 300.
        call o%new(is_ptcl=.false.)
        call o%set('xdim', real(BOX))
        call o%set('ydim', real(BOX))
        movie         = body//'.mrc'
        fbody         = ''
        dir_out       = './'
        frame_counter = 0
        call iter%iterate(params, cline, ctfvars, o, fbody, frame_counter, movie, dir_out)
        call assert_true(file_exists(body//'_intg.mrc') .and. file_exists(body//'_forctf.mrc'), &
            &'both sums are written, whatever became of the patches')
        call model%read(string(body//'.mmodel'), params)
        accepted = model%patch_accepted
        npatch   = [model%nx_patch, model%ny_patch]
        gof      = [o%get('gofx'), o%get('gofy')]
        bid      = o%get('bid')
        call model%kill
        call o%kill
        call cline%kill
    end subroutine corrected

    ! The patch model is accepted when both fit RMSDs are below four pixels; else the grid is halved and tried
    ! once more; else the movie is corrected by its global shifts alone. Without the threshold it is accepted
    ! as it is
    subroutine test_patch_decisions()
        real    :: gof(2), bid
        integer :: npatch(2)
        logical :: accepted
        write(*,'(A)') 'test_patch_decisions'
        call set_fixed_seed(20261229)
        ! signal everywhere: every patch finds the drift's remainder, none
        call write_movie('signal_all', SIGNAL_ALL)
        call corrected('signal_all', 'yes', accepted, npatch, gof, bid)
        call assert_true(accepted .and. all(npatch == GRID) .and. all(gof < 4.), 'patches that agree are accepted on the first grid')
        call assert_true(bid > 0., 'and the row carries their local offsets')
        ! no signal in the outermost patches: their shifts are noise, and the halved grid's patches all hold signal
        call write_movie('signal_inside', SIGNAL_INSIDE)
        call corrected('signal_inside', 'yes', accepted, npatch, gof, bid)
        call assert_true(accepted .and. all(npatch == GRID/2) .and. all(gof < 4.), &
            &'a grid that does not fit is halved once, and the halved grid is accepted when it fits')
        ! no signal at all: neither grid fits
        call write_movie('signal_none', SIGNAL_NONE)
        call corrected('signal_none', 'yes', accepted, npatch, gof, bid)
        call assert_true(.not. accepted .and. any(gof >= 4.) .and. bid == 0., &
            &'when the halved grid does not fit either, the movie falls back to its global correction')
        call corrected('signal_none', 'no', accepted, npatch, gof, bid)
        call assert_true(accepted .and. all(npatch == GRID) .and. any(gof >= 4.), &
            &'without the threshold the first grid is accepted although it does not fit')
    end subroutine test_patch_decisions

    ! A window of a time series goes through the same iterator, with a b-factor on the alignment's weights: its
    ! sum is written under the window's name, and nothing that describes a movie
    subroutine test_time_series_window()
        class(parameters),          allocatable, target :: params
        class(motion_correct_iter), allocatable         :: iter
        type(cmdline)   :: cline
        type(ctfparams) :: ctfvars
        type(ori)       :: o
        type(string)    :: fbody, dir_out, movie
        integer         :: frame_counter
        write(*,'(A)') 'test_time_series_window'
        allocate(params, iter)
        params%scale_movies   = 1.
        params%hp             = 60.
        params%lpstart        = 8.
        params%lpstop         = 5.
        params%trs            = 10.
        params%bfac           = 5.
        params%wcrit_enum     = CORRW_CRIT
        params%eer_upsampling = 1
        params%mcpatch        = 'yes'
        params%mcpatch_thres  = 'yes'
        params%mcconvention   = 'simple'
        params%nxpatch        = GRID
        params%nypatch        = GRID
        call cline%set('nxpatch', GRID)
        call cline%set('nypatch', GRID)
        call cline%set('bfac',    5.)
        ctfvars%smpd = 1.
        ctfvars%kv   = 300.
        call o%new(is_ptcl=.false.)
        call o%set('xdim', real(BOX))
        call o%set('ydim', real(BOX))
        movie         = 'signal_all.mrc'
        fbody         = 'tseries_win1'
        dir_out       = './'
        frame_counter = 0
        call iter%iterate(params, cline, ctfvars, o, fbody, frame_counter, movie, dir_out, tseries='yes')
        call assert_true(file_exists('tseries_win1_intg.mrc') .and. o%isthere('intg'), 'the window''s sum is written and named on its row')
        call assert_true(.not. file_exists('tseries_win1_forctf.mrc') .and. .not. file_exists('tseries_win1.mmodel') &
            &.and. .not. o%isthere('mcmodel'), 'a window gets no sum for the CTF and no motion model')
        call o%kill
        call cline%kill
    end subroutine test_time_series_window

end module simple_motion_correct_iter_tester
