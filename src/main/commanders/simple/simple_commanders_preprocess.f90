!@descr: for pre-processing (motion correction, CTF estimation etc.)
module simple_commanders_preprocess
use simple_commanders_api
use simple_motion_correct_utils, only: flip_gain
use simple_mini_stream_utils,    only: segdiampick_preprocess
use simple_gui_communicator,     only: gui_communicator
implicit none
#include "simple_local_flags.inc"

type, extends(commander_base) :: commander_preprocess
  contains
    procedure :: execute      => exec_preprocess
end type commander_preprocess

type, extends(commander_base) :: commander_motion_correct
  contains
    procedure :: execute      => exec_motion_correct
end type commander_motion_correct

type, extends(commander_base) :: commander_gen_pspecs_and_thumbs
  contains
    procedure :: execute      => exec_gen_pspecs_and_thumbs
end type commander_gen_pspecs_and_thumbs

type, extends(commander_base) :: commander_ctf_estimate
  contains
    procedure :: execute      => exec_ctf_estimate
end type commander_ctf_estimate

contains

    ! Unified preprocess workflow (shared-memory/worker + distributed master)
    ! driven by runtime polymorphism (strategy pattern).
    subroutine exec_preprocess( self, cline )
        use simple_core_module_api,     only: simple_end
        use simple_preprocess_strategy, only: preprocess_strategy, create_preprocess_strategy
        use simple_cmdline,             only: cmdline
        use simple_parameters,          only: parameters
        class(commander_preprocess), intent(inout) :: self
        class(cmdline),              intent(inout) :: cline
        class(preprocess_strategy), allocatable :: strategy
        type(gui_communicator) :: gui_comm
        type(parameters)       :: params
        ! Ensure the distributed scripts see the correct program name.
        call cline%set('prg', 'preprocess')
        ! General
        call cline%set('oritype', 'mic')
        if( .not. cline%defined('stream')  ) call cline%set('stream',  'no')
        if( .not. cline%defined('mkdir')   ) call cline%set('mkdir',  'yes')
        ! Motion correction
        if( .not. cline%defined('trs')            ) call cline%set('trs',               20.)
        if( .not. cline%defined('lpstart')        ) call cline%set('lpstart',            8.)
        if( .not. cline%defined('lpstop')         ) call cline%set('lpstop',             5.)
        if( .not. cline%defined('bfac')           ) call cline%set('bfac',              50.)
        if( .not. cline%defined('mcconvention')   ) call cline%set('mcconvention', 'simple')
        if( .not. cline%defined('eer_upsampling') ) call cline%set('eer_upsampling',      1)
        if( .not. cline%defined('mcpatch')        ) call cline%set('mcpatch',         'yes')
        if( .not. cline%defined('mcpatch_thres')  ) call cline%set('mcpatch_thres',   'yes')
        if( .not. cline%defined('algorithm')      ) call cline%set('algorithm',     'patch')
        ! CTF estimation
        if( .not. cline%defined('pspecsz')         ) call cline%set('pspecsz',          512)
        if( .not. cline%defined('hp_ctf_estimate') ) call cline%set('hp_ctf_estimate',  30.)
        if( .not. cline%defined('lp_ctf_estimate') ) call cline%set('lp_ctf_estimate',   5.)
        if( .not. cline%defined('dfmin')           ) call cline%set('dfmin',  DFMIN_DEFAULT)
        if( .not. cline%defined('dfmax')           ) call cline%set('dfmax',  DFMAX_DEFAULT)
        if( .not. cline%defined('ctfpatch')        ) call cline%set('ctfpatch',       'yes')
        ! Extraction
        if( .not. cline%defined('pcontrast') ) call cline%set('pcontrast', 'black')
        strategy = create_preprocess_strategy(cline)
        call strategy%initialize(params, cline)
        call gui_comm%new(params)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call gui_comm%add_metadata(params%projfile, oritype='mic')
        call gui_comm%kill()
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_preprocess

    ! Unified motion_correct workflow (worker/shared-memory + distributed master)
    ! driven by runtime polymorphism (strategy pattern).
    subroutine exec_motion_correct( self, cline )
        use simple_core_module_api,         only: simple_end
        use simple_motion_correct_strategy, only: motion_correct_strategy, create_motion_correct_strategy
        use simple_cmdline,                 only: cmdline
        use simple_parameters,              only: parameters
        class(commander_motion_correct), intent(inout) :: self
        class(cmdline),                  intent(inout) :: cline
        class(motion_correct_strategy), allocatable :: strategy
        type(parameters)       :: params
        type(gui_communicator) :: gui_comm
        ! Helps distributed job script generation if it relies on 'prg'
        call cline%set('prg', 'motion_correct')
        if( .not. cline%defined('mkdir')          ) call cline%set('mkdir',           'yes')
        if( .not. cline%defined('trs')            ) call cline%set('trs',               20.)
        if( .not. cline%defined('lpstart')        ) call cline%set('lpstart',            8.)
        if( .not. cline%defined('lpstop')         ) call cline%set('lpstop',             5.)
        if( .not. cline%defined('bfac')           ) call cline%set('bfac',              50.)
        if( .not. cline%defined('mcconvention')   ) call cline%set('mcconvention', 'simple')
        if( .not. cline%defined('wcrit')          ) call cline%set('wcrit',       'softmax')
        if( .not. cline%defined('eer_upsampling') ) call cline%set('eer_upsampling',      1)
        if( .not. cline%defined('mcpatch')        ) call cline%set('mcpatch',         'yes')
        if( .not. cline%defined('mcpatch_thres')  ) call cline%set('mcpatch_thres',   'yes')
        if( .not. cline%defined('algorithm')      ) call cline%set('algorithm',     'patch')
        ! Always motion_correct micrographs/movies segment
        call cline%set('oritype', 'mic')
        strategy = create_motion_correct_strategy(cline)
        call strategy%initialize(params, cline)
        call gui_comm%new(params)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call gui_comm%add_metadata(params%projfile, oritype='mic')
        call gui_comm%kill()
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_motion_correct

    ! Unified gen_pspecs_and_thumbs workflow (worker/shared-memory + distributed master)
    ! driven by runtime polymorphism (strategy pattern).
    subroutine exec_gen_pspecs_and_thumbs( self, cline )
        use simple_core_module_api,                only: simple_end
        use simple_gen_pspecs_and_thumbs_strategy, only: gen_pspecs_and_thumbs_strategy, create_gen_pspecs_and_thumbs_strategy
        use simple_cmdline,                        only: cmdline
        use simple_parameters,                     only: parameters
        class(commander_gen_pspecs_and_thumbs), intent(inout) :: self
        class(cmdline),                         intent(inout) :: cline
        class(gen_pspecs_and_thumbs_strategy), allocatable :: strategy
        type(parameters) :: params
        ! Helps distributed job script generation if it relies on 'prg'
        call cline%set('prg', 'gen_pspecs_and_thumbs')
        call cline%set('oritype', 'mic')
        if( .not. cline%defined('mkdir') ) call cline%set('mkdir', 'yes')
        strategy = create_gen_pspecs_and_thumbs_strategy(cline)
        call strategy%initialize(params, cline)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_gen_pspecs_and_thumbs

    ! Unified ctf_estimate workflow (worker/shared-memory + distributed master)
    ! driven by runtime polymorphism (strategy pattern).
    subroutine exec_ctf_estimate( self, cline )
        use simple_core_module_api,       only: simple_end
        use simple_ctf_estimate_strategy, only: ctf_estimate_strategy, create_ctf_estimate_strategy
        use simple_cmdline,               only: cmdline
        use simple_parameters,            only: parameters
        class(commander_ctf_estimate), intent(inout) :: self
        class(cmdline),                intent(inout) :: cline
        class(ctf_estimate_strategy), allocatable :: strategy
        type(parameters)       :: params
        type(gui_communicator) :: gui_comm
        ! Helps distributed job script generation if it relies on 'prg'
        call cline%set('prg', 'ctf_estimate')
        if( .not. cline%defined('mkdir')   ) call cline%set('mkdir',   'yes')
        if( .not. cline%defined('pspecsz') ) call cline%set('pspecsz',   512)
        if( .not. cline%defined('hp')      ) call cline%set('hp',        30.)
        if( .not. cline%defined('lp')      ) call cline%set('lp',         5.)
        if( .not. cline%defined('dfmin')   ) call cline%set('dfmin', DFMIN_DEFAULT)
        if( .not. cline%defined('dfmax')   ) call cline%set('dfmax', DFMAX_DEFAULT)
        if( .not. cline%defined('ctfpatch')) call cline%set('ctfpatch', 'yes')
        ! Always work on the micrograph/movies segment
        call cline%set('oritype', 'mic')
        strategy = create_ctf_estimate_strategy(cline)
        call strategy%initialize(params, cline)
        call gui_comm%new(params)
        call strategy%execute(params, cline)
        call strategy%finalize_run(params, cline)
        call strategy%cleanup(params, cline)
        call gui_comm%add_metadata(params%projfile, oritype='mic')
        call gui_comm%kill()
        call simple_end(strategy%end_message())
        if( allocated(strategy) ) deallocate(strategy)
    end subroutine exec_ctf_estimate

end module simple_commanders_preprocess
