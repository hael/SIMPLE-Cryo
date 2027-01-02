!@descr: standalone opening from a micrograph project or a preprocessing folder
module simple_commanders_stream_opening
use simple_defs,                 only: logfhandle
use simple_error,                only: simple_exception
use simple_jiffys,               only: simple_end
use simple_string,               only: string
use simple_syslib,               only: simple_abspath
use simple_cmdline,              only: cmdline
use simple_commander_base,       only: commander_base
use simple_stream_stage_opening, only: stream_stage_opening, OPENING_FAILED
use simple_stream_sigterm,       only: install_sigterm_handler, restore_sigterm_handler, sigterm_received
use simple_stream_mic_intake,    only: EXTRACT_NTHR
use simple_master_layout,        only: master_threads
implicit none
public :: commander_stream_opening
private
#include "simple_local_flags.inc"

type, extends(commander_base) :: commander_stream_opening
  contains
    procedure :: execute => exec_opening
end type commander_stream_opening

contains

    subroutine exec_opening( self, cline )
        class(commander_stream_opening), intent(inout) :: self
        class(cmdline),                  intent(inout) :: cline
        class(stream_stage_opening), allocatable :: stage
        type(string) :: source, message
        logical      :: project, failed
        integer      :: cores
        project = cline%defined('projfile')
        if( project .eqv. cline%defined('dir_target') ) THROW_HARD('Supply exactly one of projfile and dir_target')
        if( project )then
            source = simple_abspath(cline%get_carg('projfile'))
            call cline%delete('projfile')
        else
            source = simple_abspath(cline%get_carg('dir_target'),check_exists=.false.)
            call cline%delete('dir_target')
        endif
        cores = 0
        if( cline%defined('ncpus') ) cores = cline%get_iarg('ncpus')
        if( cores < 0 ) THROW_HARD('ncpus must be nonnegative')
        cores = master_threads(cores)
        if( cores < EXTRACT_NTHR ) THROW_HARD('Opening extraction requires at least four CPUs')
        call cline%set('ncpus',cores)
        call cline%set('nthr',cores)
        call cline%set('mkdir','yes')
        call install_sigterm_handler()
        allocate(stage)
        call stage%new(cline,source,project)
        do while( .not. stage%finished() )
            if( sigterm_received() ) exit
            call stage%iterate()
        enddo
        call stage%finalize()
        failed = stage%outcome == OPENING_FAILED
        message = stage%message
        call stage%kill()
        call restore_sigterm_handler()
        if( failed ) THROW_HARD(message%to_char())
        call simple_end('**** SIMPLE_OPENING '//message%to_char()//' ****')
    end subroutine exec_opening

end module simple_commanders_stream_opening
