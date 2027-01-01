!@descr: for picking, extraction, and making picking references
module simple_commanders_pick
use simple_commanders_api
use simple_gui_communicator, only: gui_communicator
implicit none

public :: commander_pick
public :: commander_extract
public :: commander_reextract
public :: commander_pick_extract
public :: commander_make_pickrefs
private
#include "simple_local_flags.inc"

type, extends(commander_base) :: commander_pick
  contains
    procedure :: execute      => exec_pick
end type commander_pick

type, extends(commander_base) :: commander_extract
  contains
    procedure :: execute      => exec_extract
end type commander_extract

type, extends(commander_base) :: commander_reextract
  contains
    procedure :: execute      => exec_reextract
end type commander_reextract

type, extends(commander_base) :: commander_pick_extract
  contains
    procedure :: execute      => exec_pick_extract
end type commander_pick_extract

type, extends(commander_base) :: commander_make_pickrefs
  contains
    procedure :: execute      => exec_make_pickrefs
end type commander_make_pickrefs

contains

    subroutine exec_pick( self, cline )
        use simple_core_module_api, only: simple_end
        use simple_pick_strategy,   only: pick_strategy, create_pick_strategy
        use simple_cmdline,         only: cmdline
        use simple_parameters,      only: parameters
        class(commander_pick), intent(inout) :: self
        class(cmdline),        intent(inout) :: cline
        class(pick_strategy), allocatable :: strategy
        type(parameters)       :: params
        type(string)           :: which_picker
        type(gui_communicator) :: gui_comm
        call cline%set('prg', 'pick')
        call cline%set('oritype', 'mic')
        if( .not. cline%defined('mkdir')        ) call cline%set('mkdir',       'yes')
        if( .not. cline%defined('pcontrast')    ) call cline%set('pcontrast', 'black')
        if( .not. cline%defined('thres')        ) call cline%set('thres',          0.) ! 0: a third of the reference box, as in the stream
        if( .not. cline%defined('pick_roi')     ) call cline%set('pick_roi',    'yes')
        if( .not. cline%defined('backgr_subtr') ) call cline%set('backgr_subtr', 'no')
        if( .not. cline%defined('picker')       ) call cline%set('picker',      'new')
        if( .not. cline%defined('lp')           ) call cline%set('lp', PICK_LP_DEFAULT)
        ! ndev default depends on picker choice
        which_picker = cline%get_carg('picker')
        if( which_picker .eq. 'segdiam' .and. .not. cline%defined('ndev') ) call cline%set('ndev', 1.5)
        if( .not. cline%defined('ndev')         ) call cline%set('ndev',         2.0)
        strategy = create_pick_strategy(cline)
        call strategy%initialize(params, cline)
        call gui_comm%new(params)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call gui_comm%add_metadata(params%projfile, oritype='mic')
        call gui_comm%kill()
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_pick

    subroutine exec_extract( self, cline )
        use simple_core_module_api,  only: simple_end
        use simple_extract_strategy, only: extract_strategy, create_extract_strategy
        use simple_cmdline,          only: cmdline
        use simple_parameters,       only: parameters
        class(commander_extract), intent(inout) :: self
        class(cmdline),           intent(inout) :: cline
        class(extract_strategy), allocatable :: strategy
        type(parameters)       :: params
        type(gui_communicator) :: gui_comm
        ! Helps distributed job script generation if it relies on 'prg'
        call cline%set('prg', 'extract')
        if( .not. cline%defined('mkdir')          ) call cline%set('mkdir',          'yes')
        if( .not. cline%defined('outside')        ) call cline%set('outside',         'no')
        if( .not. cline%defined('pcontrast')      ) call cline%set('pcontrast',    'black')
        if( .not. cline%defined('stream')         ) call cline%set('stream',          'no')
        if( .not. cline%defined('extractfrommov') ) call cline%set('extractfrommov',  'no')
        if( .not. cline%defined('backgr_subtr')   ) call cline%set('backgr_subtr',    'no')
        if( .not. cline%defined('wfloat16')       ) call cline%set('wfloat16',        'no')
        call validate_mov_sampling(cline)
        if( cline%defined('ctf') )then
            if( cline%get_carg('ctf').ne.'flip' .and. cline%get_carg('ctf').ne.'no' )then
                THROW_HARD('Only CTF=NO/FLIP are allowed')
            endif
        endif
        call cline%set('oritype', 'mic')
        strategy = create_extract_strategy(cline)
        call strategy%initialize(params, cline)
        call gui_comm%new(params)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call gui_comm%add_metadata(params%projfile, oritype='ptcl')
        call gui_comm%kill()
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_extract

    subroutine exec_reextract( self, cline )
        use simple_core_module_api,    only: simple_end
        use simple_reextract_strategy, only: reextract_strategy, create_reextract_strategy
        use simple_cmdline,            only: cmdline
        use simple_parameters,         only: parameters
        class(commander_reextract), intent(inout) :: self
        class(cmdline),             intent(inout) :: cline
        class(reextract_strategy), allocatable :: strategy
        type(parameters) :: params
        call cline%set('prg', 'reextract')
        if( .not. cline%defined('mkdir')          ) call cline%set('mkdir',          'yes')
        if( .not. cline%defined('pcontrast')      ) call cline%set('pcontrast',    'black')
        if( .not. cline%defined('oritype')        ) call cline%set('oritype',     'ptcl3D')
        if( .not. cline%defined('extractfrommov') ) call cline%set('extractfrommov',  'no')
        if( .not. cline%defined('backgr_subtr')   ) call cline%set('backgr_subtr',    'no')
        if( .not. cline%defined('wfloat16')       ) call cline%set('wfloat16',        'no')
        call validate_mov_sampling(cline)
        strategy = create_reextract_strategy(cline)
        call strategy%initialize(params, cline)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_reextract

    ! The sampling of particles cut from the movie's frames is the micrograph's or the native one, and the native
    ! one is asked for only with the frames: checked on the command line, after extractfrommov has its default
    subroutine validate_mov_sampling( cline )
        class(cmdline), intent(in) :: cline
        type(string) :: sampling
        if( .not. cline%defined('mov_sampling') ) return
        sampling = cline%get_carg('mov_sampling')
        select case(sampling%to_char())
            case('micrograph')
            case('native')
                if( cline%get_carg('extractfrommov').ne.'yes' ) THROW_HARD('mov_sampling=native needs extractfrommov=yes')
            case default
                THROW_HARD('mov_sampling must be micrograph or native')
        end select
    end subroutine validate_mov_sampling

    ! Stream only application: the stream's pick-and-extract job, its picks and then their extraction (run_pick_extract)
    subroutine exec_pick_extract( self, cline )
        use simple_extract_strategy, only: run_pick_extract
        class(commander_pick_extract), intent(inout) :: self
        class(cmdline),                intent(inout) :: cline
        call cline%set('oritype', 'mic')
        if( .not. cline%defined('extract') ) call cline%set('extract', 'yes')
        if( cline%get_carg('extract').eq.'yes' )then
            call validate_mov_sampling(cline)
            if( cline%defined('ctf') )then
                if( cline%get_carg('ctf').ne.'flip' .and. cline%get_carg('ctf').ne.'no' )then
                    THROW_HARD('Only CTF=NO/FLIP are allowed')
                endif
            endif
        endif
        call run_pick_extract(cline)
    end subroutine exec_pick_extract

    subroutine exec_make_pickrefs( self, cline )
        use simple_pick_strategy,   only: make_pickrefs_impl
        use simple_core_module_api, only: simple_end
        class(commander_make_pickrefs), intent(inout) :: self
        class(cmdline),                 intent(inout) :: cline
        call cline%set('prg', 'make_pickrefs')
        if( .not.cline%defined('ncls') ) call cline%set('ncls', 0)
        call make_pickrefs_impl(cline)
        call simple_end('**** SIMPLE_MAKE_PICKREFS NORMAL STOP ****')
    end subroutine exec_make_pickrefs

end module simple_commanders_pick
