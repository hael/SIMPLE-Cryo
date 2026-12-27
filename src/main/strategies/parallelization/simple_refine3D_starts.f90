!@descr: whole refine3D runs side by side: each in its own directory, one job on one resident lane
! The runs are independent, as the stage-1 starts of solve3D are: each has its directory with its own project file,
! runs in shared memory there and writes nothing elsewhere. The command line goes to the lane and comes back as a
! file in that directory, so that no value is rounded on the way.
module simple_refine3D_starts
use simple_chash,          only: chash
use simple_defs,           only: logfhandle, nthr_glob
use simple_error,          only: simple_exception
use simple_fileio,         only: filepath
use simple_string,         only: string
use simple_string_utils,   only: int2str
use simple_syslib,         only: del_file
use simple_cmdline,        only: cmdline
use simple_commander_base, only: commander_base
use simple_parameters,     only: parameters
implicit none

public :: run_refine3D_starts, run_refine3D_start
private
#include "simple_local_flags.inc"

character(len=*), parameter :: START_LABEL       = 'stage-1 start'
character(len=*), parameter :: START_CLINE_FNAME = 'refine3D_start_cline.txt' ! a run's command line, in and out
character(len=7), parameter :: LAYOUT_KEYS(4)    = ['nparts ', 'ncunits', 'nthr   ', 'mlx    ']

contains

    ! Runs refine3D with clines(k) in directory dirs(k) for every k, as many side by side as the plan holds, the rest as
    ! the lanes come free; clines(k) is then as the run left it, its layout keys as given, and logs(k) names the run's
    ! log. l_ran is false, and nothing was run, where the jobs of this project's queue take no resident lanes or no two
    ! runs fit at once: the caller runs them in turn. A run that fails stops the program with its log's name
    subroutine run_refine3D_starts( dirs, clines, logs, l_ran )
        !$ use omp_lib,             only: omp_get_max_threads, omp_set_num_threads
        use simple_qsys_ctrl,       only: dealt_log_name
        use simple_qsys_env,        only: qsys_env, run_takes_lanes
        use simple_refine3D_demand, only: plan_refine3D_starts
        use simple_resource_plan,   only: resource_plan
        class(string),             intent(in)    :: dirs(:)
        type(cmdline),             intent(inout) :: clines(:)
        type(string), allocatable, intent(out)   :: logs(:)
        logical,                   intent(out)   :: l_ran
        type(chash), allocatable :: descrs(:)
        type(cmdline)       :: cline
        type(parameters)    :: params
        type(qsys_env)      :: qenv
        type(resource_plan) :: plan
        integer             :: nruns, irun, nthr_saved, nthr_glob_saved
        l_ran = .false.
        nruns = size(clines)
        if( nruns < 2 ) return
        nthr_glob_saved = nthr_glob
        nthr_saved      = nthr_glob
        !$ nthr_saved = omp_get_max_threads()
        cline = clines(1)
        call cline%set('prg',   'refine3D')
        call cline%set('mkdir', 'no')
        call params%new(cline)
        if( run_takes_lanes(params) ) call plan_refine3D_starts(params, selected_ptcls(params), nruns, plan)
        l_ran = plan%fits()
        if( l_ran )then
            params%nparts        = plan%lanes()
            params%ncunits       = plan%lanes()
            params%numlen        = len(int2str(params%nparts))
            params%nthr          = plan%lane_threads()
            params%l_nthr_absent = .false.
            write(logfhandle,'(A)') '>>> REFINE3D RUNS SIDE BY SIDE: '//int2str(nruns)//' runs, '//int2str(plan%lanes())//&
                &' at once, '//int2str(plan%lane_threads())//' threads each, on the '//trim(merge('GPU', 'CPU', plan%on_gpu()))
            call qenv%new(params, plan%lanes())
            allocate(descrs(nruns), logs(nruns))
            do irun = 1, nruns
                logs(irun) = filepath(dirs(irun), string(dealt_log_name(START_LABEL, irun)))
                cline = clines(irun)
                call cline%delete('nparts')
                ! the runs at once share the device and the memory: a run without parts is one of its ncunits
                call cline%set('ncunits', plan%lanes())
                call cline%set('nthr',    plan%lane_threads())
                call set_text(cline, 'mlx', trim(merge('yes', 'no ', plan%on_gpu())))
                call cline%write_file(filepath(dirs(irun), string(START_CLINE_FNAME)))
                call descrs(irun)%new(4)
                call descrs(irun)%set('prg',  'refine3D_start')
                call descrs(irun)%set('nthr', int2str(plan%lane_threads()))
            enddo
            call flush(logfhandle)
            call qenv%schedule_dealt_jobs(descrs, START_LABEL, plan%lanes(), dirs)
            do irun = 1, nruns
                call cline%read_file(filepath(dirs(irun), string(START_CLINE_FNAME)))
                call restore_layout_keys(clines(irun), cline)
                clines(irun) = cline
                call del_file(filepath(dirs(irun), string(START_CLINE_FNAME)))
                call descrs(irun)%kill
            enddo
            call qenv%kill
        endif
        call plan%kill
        call cline%kill
        ! the caller's threads, which the parameters of a run set
        nthr_glob = nthr_glob_saved
        !$ call omp_set_num_threads(nthr_saved)
    end subroutine run_refine3D_starts

    ! the selected particles of the project the runs start from: the records of the searched field that hold a state
    integer function selected_ptcls( params ) result( n )
        use simple_oris,       only: oris
        use simple_sp_project, only: sp_project
        class(parameters), intent(in) :: params
        type(sp_project) :: spproj
        class(oris), pointer :: field
        call spproj%read_segment(params%oritype, params%projfile)
        call spproj%ptr2oritype(params%oritype, field)
        n = field%count_state_gt_zero()
        call spproj%kill
    end function selected_ptcls

    ! the layout keys of cline as given has them, absent where given has none
    subroutine restore_layout_keys( given, cline )
        class(cmdline), intent(in)    :: given
        class(cmdline), intent(inout) :: cline
        integer :: i
        do i = 1, size(LAYOUT_KEYS)
            call cline%delete(trim(LAYOUT_KEYS(i)))
            call cline%copy_arg(given, trim(LAYOUT_KEYS(i)))
        enddo
    end subroutine restore_layout_keys

    subroutine set_text( cline, key, val )
        class(cmdline),   intent(inout) :: cline
        character(len=*), intent(in)    :: key, val
        call cline%delete(key)
        call cline%set(key, val)
    end subroutine set_text

    ! On a resident lane, in the run's directory: the whole run, from the command line that lies there, which is left as
    ! the run leaves it
    subroutine run_refine3D_start( xrefine3D )
        use simple_qsys_resident_lane, only: in_resident_lane, declare_resident_part_finished
        class(commander_base), intent(inout) :: xrefine3D
        type(cmdline) :: cline
        if( .not. in_resident_lane() ) THROW_HARD('refine3D_start runs on a resident lane; run_refine3D_start')
        call cline%read_file(string(START_CLINE_FNAME))
        call xrefine3D%execute(cline)
        call cline%write_file(string(START_CLINE_FNAME))
        call cline%kill
        call declare_resident_part_finished()
    end subroutine run_refine3D_start

end module simple_refine3D_starts
