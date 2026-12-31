!@descr: helpers for restarted execution, asynchronous execution, script-based execution etc.
module simple_exec_helpers
use simple_core_module_api
use simple_qsys_env,   only: qsys_env
use simple_parameters, only: parameters
use simple_cmdline,    only: cmdline
use simple_sp_project, only: sp_project
implicit none

public :: restarted_exec, script_exec, update_job_descriptions_in_project
public :: set_shmem_flag
private
#include "simple_local_flags.inc"

contains

    ! Each restart runs the resolved path of the running program, never a name looked up in PATH;
    ! executable stands in only where the platform cannot name the running program.
    subroutine restarted_exec( cline, prg, executable )
        use simple_syslib,       only: self_exe_path
        use simple_string_utils, only: posix_quote
        class(cmdline), intent(inout) :: cline
        class(string),  intent(in)    :: prg, executable
        type(string) :: cmd, output_fname, exe
        type(chash)  :: job_descr
        integer      :: nrestarts, i, istart, exitstat
        if( .not. cline%defined('nrestarts') )then
            THROW_HARD('nrestarts needs to be defined on command line for restarted_exec')
        else
            nrestarts = cline%get_iarg('nrestarts')
            call cline%delete('nrestarts')
            istart = 1
            if( cline%defined('istart') )then
                istart = cline%get_iarg('istart')
            endif
        endif
        if( .not. cline%defined('projfile') )then
            THROW_HARD('projfile needs to be defined on command line for restarted_exec')
        endif
        call cline%set('prg', prg)
        call cline%gen_job_descr(job_descr)
        exe = self_exe_path()
        if( exe%strlen_trim() > 0 )then
            exe = posix_quote(exe%to_char())
        else
            exe = executable
        endif
        do i = istart, nrestarts
            ! compose the command line
            output_fname = uppercase(prg%to_char())//'_OUTPUT_RESTART'//int2str(i)
            cmd = exe//' '//job_descr%chash2str()//' > '//output_fname%to_char()//' '//STDERR2STDOUT
            write(logfhandle,'(A,I0,A,A)') '>>> RESTARTED_EXEC START restart=', i, &
                ' output=', output_fname%to_char()
            call flush(logfhandle)
            ! execute
            call exec_cmdline(cmd, exitstat=exitstat)
            write(logfhandle,'(A,I0,A,I0,A,A)') '>>> RESTARTED_EXEC STOP restart=', i, &
                ' exitstat=', exitstat, ' output=', output_fname%to_char()
            if( exitstat /= 0 )then
                write(logfhandle,'(A,I0,A,A)') '>>> RESTARTED_EXEC WARNING non-zero exitstat=', &
                    exitstat, ' output=', output_fname%to_char()
            endif
            call flush(logfhandle)
        end do
        call job_descr%kill
        call output_fname%kill
    end subroutine restarted_exec

    subroutine script_exec( cline, prg, executable )
        class(cmdline), intent(inout) :: cline
        class(string),  intent(in)    :: prg, executable
        type(string)     :: projfile
        type(qsys_env)   :: qenv
        type(parameters) :: params
        ! generate script for queue submission?
        if( cline%defined('script') )then
            if( cline%get_carg('script').eq.'yes' )then
                if( .not. cline%defined('projfile') ) THROW_HARD('script-based execution route requires a project file')
                projfile = cline%get_carg('projfile')
                call cline%set('prg', prg)
                call cline%set('mkdir', 'no')
                call params%new(cline)
                call cline%delete('mkdir')
                call cline%delete('projfile')
                call cline%delete('script')
                call cline%set('projfile', projfile)
                call qenv%new(params, 1, exec_bin=executable)
                if( cline%defined('tag') )then
                    call qenv%gen_script(cline, prg//'_script'//'_'//trim(params%tag), string(uppercase(prg%to_char())//'_OUTPUT'//'_'//trim(params%tag)))
                else
                    call qenv%gen_script(cline, prg//'_script', string(uppercase(prg%to_char())//'_OUTPUT'))
                endif
                call exit
            endif
        endif
    end subroutine script_exec

    ! appends the job description of a public or stream program (simple_exec, single_exec) to its project
    subroutine update_job_descriptions_in_project( name, cline )
        class(string),  intent(in)    :: name
        class(cmdline), intent(inout) :: cline
        type(string)     :: projfile
        type(chash)      :: job_descr
        type(sp_project) :: spproj
        if( name%has_substr('print')        ) return
        if( name%has_substr('info')         ) return
        if( name%has_substr('report')       ) return
        if( .not. cline%defined('projfile') ) return
        call cline%gen_job_descr(job_descr, name)
        projfile = cline%get_carg('projfile')
        if( name == 'select_micrographs' ) projfile = cline%get_carg('outfile')
        if( file_exists(projfile) )then
            call spproj%read_non_data_segments(projfile)
            call spproj%append_job_descr2jobproc(job_descr)
            call spproj%write_non_data_segments(projfile)
        endif
    end subroutine update_job_descriptions_in_project

    ! deals with logical flag for shared memory execution
    logical function set_shmem_flag( cline )
        class(cmdline), intent(inout) :: cline
        if( cline%defined('nparts') )then
            set_shmem_flag = cline%get_iarg('nparts') == 1
        else
            set_shmem_flag = .true.
        endif
        if( set_shmem_flag ) call cline%delete('nparts')
    end function

end module simple_exec_helpers
