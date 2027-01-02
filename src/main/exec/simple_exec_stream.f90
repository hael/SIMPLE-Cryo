!@descr: execution of the stream commanders: the stream master and the stages it starts
module simple_exec_stream
use simple_cmdline,                                  only: cmdline
use simple_commanders_stream_p00_master,             only: commander_stream_p00_master
use simple_commanders_stream_p01_preprocess,         only: commander_stream_p01_preprocess
use simple_commanders_stream_p02_assign_optics,      only: commander_stream_p02_assign_optics
use simple_commanders_stream_p03_initial_analysis,   only: commander_stream_p03_initial_analysis
use simple_commanders_stream_p04_refpick_extract,    only: commander_stream_p04_refpick_extract
use simple_commanders_stream_p05_sieve_cavgs,        only: commander_stream_p05_sieve_cavgs
use simple_commanders_stream_p06_pool2D,             only: commander_stream_p06_pool2D
use simple_commanders_stream_p07_solve3D_multistate, only: commander_stream_p07_solve3D_multistate
use simple_commanders_stream_opening,                only: commander_stream_opening
implicit none

public :: exec_stream_commander
private

type(commander_stream_opening)                :: xopening
type(commander_stream_p00_master)             :: xmaster
type(commander_stream_p01_preprocess)         :: xpreprocess
type(commander_stream_p02_assign_optics)      :: xassign_optics
type(commander_stream_p03_initial_analysis)   :: xinitial_analysis
type(commander_stream_p04_refpick_extract)    :: xpick_extract
type(commander_stream_p05_sieve_cavgs)        :: xsieve_cavgs
type(commander_stream_p06_pool2D)             :: xpool2D
type(commander_stream_p07_solve3D_multistate) :: xsolve3D_multistate

contains

    subroutine exec_stream_commander(which, cline, l_silent, l_did_execute)
        character(len=*), intent(in)    :: which
        class(cmdline),   intent(inout) :: cline
        logical,          intent(inout) :: l_did_execute
        logical,          intent(out)   :: l_silent
        if( l_did_execute )return
        l_silent      = .false.
        l_did_execute = .true.
        select case(trim(adjustl(which)))
            case( 'master' )
                call xmaster%execute(cline)
            case( 'preproc' )
                call xpreprocess%execute(cline)
            case( 'assign_optics' )
                call xassign_optics%execute(cline)
            case( 'opening' )
                call xopening%execute(cline)
            case( 'gen_pickrefs' )
                call xinitial_analysis%execute(cline)
            case( 'pick_extract' )
                call xpick_extract%execute(cline)
            case( 'sieve_cavgs' )
                call xsieve_cavgs%execute(cline)
            case( 'pool2D' )
                call xpool2D%execute(cline)
            case( 'solve3D_stream' )
                call xsolve3D_multistate%execute(cline)
            case default
                l_did_execute = .false.
        end select
    end subroutine exec_stream_commander

end module simple_exec_stream
