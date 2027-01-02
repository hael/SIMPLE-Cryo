!@descr: shared discovery, pooled picking and extraction of stream micrograph sets
module simple_stream_mic_intake
use simple_core_module_api,    only: string, logfhandle, timer_int_kind, simple_gettime, cast_time_char, SHORTWAIT, &
    &DIR_STREAM, DIR_STREAM_COMPLETED, DIR_PICKER, DIR_EXTRACT, METADATA_EXT, simple_mkdir, simple_chdir, &
    &simple_getcwd, simple_abspath, dir_exists, simple_copy_file, int2str, int2str_pad, &
    &file_exists, simple_list_files_regexp, STREAM_FINISHED_MARKER
use simple_cmdline,            only: cmdline
use simple_sp_project,         only: sp_project
use simple_qsys_env,           only: qsys_env
use simple_qsys_async_job,     only: qsys_async_job, ASYNC_JOB_DONE, ASYNC_JOB_FAILED, ASYNC_JOB_IDLE
use simple_rec_list,           only: rec_list, project_rec
use simple_stream_watcher,     only: stream_watcher
use simple_stream_utils,       only: import_new_projects, upstream_done
use simple_segdiam_bin_picker, only: segdiam_bin_picker
use simple_mic_selection,      only: reject_mics_without_particles
use simple_stream_sigterm,     only: sigterm_received
implicit none
public :: stream_mic_intake, start_extract, finish_extract, EXTRACT_NTHR, local_project
private
#include "simple_local_flags.inc"

integer, parameter :: MAX_PROJECTS_IMPORT = 50 ! completed upstream projects taken per pass
integer, parameter :: EXTRACT_NTHR        = 4  ! threads of each extraction (one per project, several at once)

type :: stream_mic_intake
    type(string),         allocatable :: pending(:)
    integer,              allocatable :: taken(:)
    logical,              allocatable :: published(:)
    integer                           :: next = 1
    type(sp_project),     allocatable :: spproj_part                     ! one project of the "all" set
    type(stream_watcher)              :: project_buff
    type(rec_list)                    :: project_list                    ! one record per accepted imported micrograph
    type(rec_list)                    :: extracted_project_list          ! one record per extracted micrograph of the "all" set
    type(segdiam_bin_picker)          :: picker
    type(qsys_async_job), allocatable :: extract_jobs(:)                 ! the "all" extractions, one per project
    logical,              allocatable :: extract_collected(:)
    integer                           :: n_mics_imported     = 0
    integer                           :: n_ptcls_imported    = 0
    integer                           :: n_extract_started   = 0
    integer                           :: n_extract_done      = 0
    logical                           :: l_attached          = .false.
    logical                           :: l_waiting_logged    = .false.
    integer(timer_int_kind)           :: upstream_done_since = 0
    integer(timer_int_kind)           :: last_watch          = 0
    logical                           :: l_watch_capped      = .false.
    logical                           :: l_upstream_quiet    = .false.
    integer                           :: settle_s            = SHORTWAIT ! an upstream project is taken once untouched longer than this;
  contains
    procedure :: new
    procedure :: attach
    procedure :: discover
    procedure :: admit
    procedure :: import
    procedure :: update_upstream_state
    procedure :: pick_remaining
    procedure :: submit
    procedure :: collect
    procedure :: cancel
    procedure :: kill
end type stream_mic_intake

contains

    subroutine new( self )
        class(stream_mic_intake), intent(inout) :: self
        call self%kill()
        allocate(self%pending(0),self%taken(0))
        allocate(self%spproj_part, self%extract_jobs(0), self%extract_collected(0))
    end subroutine new

    subroutine cancel( self )
        class(stream_mic_intake), intent(inout) :: self
        integer :: i
        if( allocated(self%extract_jobs) )then
            do i = 1,size(self%extract_jobs)
                call self%extract_jobs(i)%cancel()
            enddo
        endif
    end subroutine cancel

    subroutine kill( self )
        class(stream_mic_intake), intent(inout) :: self
        integer :: i
        if( allocated(self%pending) ) deallocate(self%pending)
        if( allocated(self%taken) ) deallocate(self%taken)
        if( allocated(self%published) ) deallocate(self%published)
        self%next = 1
        call self%project_buff%kill
        call self%picker%kill
        if( allocated(self%extract_jobs) )then
            do i = 1,size(self%extract_jobs)
                call self%extract_jobs(i)%kill
            enddo
            deallocate(self%extract_jobs)
        endif
        if( allocated(self%extract_collected) ) deallocate(self%extract_collected)
        if( allocated(self%spproj_part) )then
            call self%spproj_part%kill()
            deallocate(self%spproj_part)
        endif
        call self%project_list%kill()
        call self%extracted_project_list%kill()
        self%n_mics_imported   = 0
        self%n_ptcls_imported  = 0
        self%n_extract_started = 0
        self%n_extract_done    = 0
        self%l_attached        = .false.
        self%l_waiting_logged  = .false.
        self%upstream_done_since = 0
        self%last_watch        = 0
        self%l_watch_capped    = .false.
        self%l_upstream_quiet  = .false.
    end subroutine kill

    ! Starts watching the upstream completed-projects folder once preprocessing has created it.
    subroutine attach( self, dir_target )
        class(stream_mic_intake), intent(inout) :: self
        class(string),            intent(in)    :: dir_target
        type(string) :: completed
        logical      :: l_ready
        completed = dir_target//'/'//DIR_STREAM_COMPLETED
        l_ready   = dir_exists(dir_target)
        if( l_ready ) l_ready = dir_exists(dir_target//'/'//DIR_STREAM)
        if( l_ready ) l_ready = dir_exists(completed)
        if( .not. l_ready )then
            if( .not. self%l_waiting_logged )then
                write(logfhandle,'(A)') '>>> WAITING FOR '//completed%to_char()//' TO BE GENERATED'
                self%l_waiting_logged = .true.
            endif
            return
        endif
        write(logfhandle,'(A)') '>>> '//completed%to_char()//' FOUND'
        self%project_buff = stream_watcher(self%settle_s, simple_abspath(completed), spproj=.true., nretries=10)
        self%l_attached   = .true.
    end subroutine attach

    ! One record per accepted micrograph of the newly completed upstream projects.
    subroutine import( self )
        class(stream_mic_intake), intent(inout) :: self
        type(string), allocatable :: projects(:)
        integer :: nprojects
        self%last_watch = simple_gettime()
        call self%project_buff%watch(nprojects, projects, max_nmovies=MAX_PROJECTS_IMPORT)
        self%l_watch_capped = nprojects == MAX_PROJECTS_IMPORT
        if( nprojects == 0 ) return
        ! new projects: preprocessing is quiet only after another watch finds nothing
        self%upstream_done_since = 0
        call import_new_projects(self%project_list, projects, self%n_mics_imported, self%n_ptcls_imported,&
            &ignore_ptcls=.true., check_state=.true.)
        call self%project_buff%add2history(projects)
        write(logfhandle,'(A,I6)') '>>> # MICROGRAPHS IMPORTED : ', self%n_mics_imported
        write(logfhandle,'(A,A)')  '>>> LAST IMPORT AT         : ', cast_time_char(simple_gettime())
    end subroutine import

    ! l_upstream_quiet: preprocessing is idle or stopped (its marker in dir_target) and a watch made
    ! a settle time after it was first seen found nothing, so every project it handed on before
    ! its marker has settled and been imported. Once acted on, it is not taken back: the plan goes
    ! on with the micrographs it has.
    subroutine update_upstream_state( self, dir_target )
        class(stream_mic_intake), intent(inout) :: self
        class(string),            intent(in)    :: dir_target
        if( .not. upstream_done(dir_target) )then
            self%upstream_done_since = 0
            self%l_upstream_quiet    = .false.
            return
        endif
        if( self%upstream_done_since == 0 ) self%upstream_done_since = simple_gettime()
        self%l_upstream_quiet = .not. self%l_watch_capped
        if( self%l_upstream_quiet ) self%l_upstream_quiet = self%last_watch - self%upstream_done_since > max(self%settle_s, 0)
    end subroutine update_upstream_state

    ! Discovery never admits. Keep settled paths by set number until the producer
    ! resolves their predecessors. A finished folder also waits for its last rename.
    subroutine discover( self, root, settled, ok )
        use simple_stream_job_sets, only: read_resolved_sets, set_number
        class(stream_mic_intake), intent(inout) :: self
        class(string),            intent(in)    :: root
        logical,                  intent(out)   :: settled, ok
        type(string), allocatable :: arrived(:), all_files(:)
        type(string) :: tmp
        logical, allocatable :: resolved(:)
        integer :: i, j, n, id, nall
        logical :: done
        settled = .false.
        ok = .true.
        if( .not. self%l_attached ) call self%attach(root)
        if( .not. self%l_attached ) return
        call read_resolved_sets(root,resolved,ok)
        if( .not. ok ) return
        ok = .false.
        if( allocated(self%published) )then
            if( .not. allocated(resolved) ) return
            n = size(self%published)
            if( size(resolved) < n ) return
            if( any(self%published .neqv. resolved(:n)) ) return
        else if( allocated(resolved) .and. size(self%taken) > 0 )then
            return
        endif
        call move_alloc(resolved,self%published)
        done = file_exists(root//'/'//STREAM_FINISHED_MARKER)
        self%last_watch = simple_gettime()
        call self%project_buff%watch(n,arrived)
        if( n > 0 )then
            call self%project_buff%add2history(arrived)
            self%upstream_done_since = 0
        endif
        do i=1,n
            id = set_number(arrived(i))
            if( id <= 0 ) return
            if( any(self%taken == id) ) cycle
            j = 1
            do while( j <= size(self%pending) )
                if( set_number(self%pending(j)) >= id ) exit
                j = j+1
            enddo
            if( j <= size(self%pending) )then
                if( set_number(self%pending(j)) == id ) cycle
            endif
            tmp = arrived(i)
            self%pending = [self%pending(:j-1),tmp,self%pending(j:)]
        enddo
        ok = .true.
        if( .not. done )then
            self%upstream_done_since = 0
            return
        endif
        if( self%upstream_done_since == 0 ) self%upstream_done_since = self%last_watch
        if( self%last_watch-self%upstream_done_since <= self%settle_s ) return
        call simple_list_files_regexp(root//'/'//DIR_STREAM_COMPLETED,'\.simple$',all_files)
        nall = 0
        if( allocated(all_files) ) nall = size(all_files)
        settled = nall == self%project_buff%n_history
        if( .not. settled ) self%upstream_done_since = 0
    end subroutine discover

    ! A gap is explicit. Never infer it from a short directory listing.
    subroutine admit( self, finishing, settled, source, ok )
        use simple_stream_job_sets, only: set_number
        class(stream_mic_intake), intent(inout) :: self
        logical,                  intent(in)    :: finishing, settled
        type(string),             intent(out)   :: source
        logical,                  intent(out)   :: ok
        integer :: id
        source = ''
        ok = .true.
        if( allocated(self%published) )then
            do while( self%next <= size(self%published) )
                if( self%published(self%next) ) exit
                self%next = self%next+1
            enddo
            if( self%next > size(self%published) )then
                if( settled .and. size(self%pending) > 0 ) ok = .false.
                return
            endif
            if( size(self%pending) == 0 )then
                ok = .not. settled
                return
            endif
            id = set_number(self%pending(1))
            if( id /= self%next )then
                ok = id > self%next .and. .not. settled
                return
            endif
            self%next = self%next+1
        else
            if( finishing .and. .not. settled ) return
            if( size(self%pending) == 0 ) return
            id = set_number(self%pending(1))
        endif
        source = self%pending(1)
        self%pending = self%pending(2:)
        self%taken = [self%taken,id]
    end subroutine admit

    function local_project( cwd, n ) result( fname )
        class(string), intent(in) :: cwd
        integer,       intent(in) :: n
        type(string) :: fname
        fname = cwd//'/'//DIR_STREAM//'all/'//int2str_pad(n,5)//METADATA_EXT
    end function local_project

    ! The initial analysis supplies the limit and the progress sink.
    subroutine pick_remaining( self, qenv, cwd, pcontrast, box, limit, notify )
        class(stream_mic_intake), intent(inout) :: self
        class(qsys_env),          intent(inout) :: qenv
        class(string),            intent(in)    :: cwd
        character(len=*),         intent(in)    :: pcontrast
        integer,                  intent(in)    :: box, limit
        interface
            subroutine notify( message )
                character(len=*), intent(in) :: message
            end subroutine notify
        end interface
        type(project_rec) :: prec
        type(string)      :: cur_projname, proj_local
        integer           :: iproj, i, nmics
        call simple_mkdir(DIR_STREAM)
        call simple_mkdir(DIR_STREAM//'all')
        write(logfhandle,'(A,I0)') '>>> PICKING AND EXTRACTING ALL UNPROCESSED PROJECTS IN project_list; # INCLUDED : ',&
            &count(self%project_list%get_included_flags())
        if( count(self%project_list%get_included_flags()) < limit )then
            do iproj = 1, self%project_list%size()
                ! picking runs in-process; stop between projects, each of which is complete
                if( sigterm_received() ) return
                ! the cap holds within a pass too: no project is started once it is reached
                if( count(self%project_list%get_included_flags()) >= limit ) exit
                call self%project_list%at(iproj, prec)
                if( prec%included ) cycle
                cur_projname = prec%projname
                proj_local = local_project(cwd,self%n_extract_started+1)
                write(logfhandle,'(A,A,A)') '>>> PICKING PROJECT : ', cur_projname%to_char(), proj_local%to_char()
                call simple_copy_file(cur_projname, proj_local)
                call self%spproj_part%read(proj_local)
                nmics = self%spproj_part%os_mic%get_noris()
                if( nmics == 0 )then
                    ! nothing to extract: counted as collected so the sieve's final ingestion is not held up
                    call self%spproj_part%kill()
                    call self%submit(qenv,proj_local,string(DIR_EXTRACT//'all'),box,0,skip=.true.)
                    cycle
                endif
                call notify('picking particles')
                call simple_mkdir(DIR_PICKER//'all')
                call simple_chdir(DIR_PICKER//'all')
                call self%picker%pick(self%spproj_part, pcontrast, nmics)
                call simple_chdir(cwd)
                call notify('extracting particles')
                call self%submit(qenv,proj_local,string(DIR_EXTRACT//'all'),box,self%spproj_part%os_mic%get_noris())
                call notify('complete')
                call self%spproj_part%kill()
                ! flag every record of this project as picked, so it is never picked again
                do i = 1, self%project_list%size()
                    call self%project_list%at(i, prec)
                    if( prec%included ) cycle
                    if( prec%projname%to_char() /= cur_projname%to_char() ) cycle
                    prec%included = .true.
                    prec%projname = proj_local
                    call self%project_list%replace_at(i, prec)
                end do
            end do
        end if
    end subroutine pick_remaining

    subroutine submit( self, qenv, proj_local, outdir, box, nmics, skip )
        class(stream_mic_intake), intent(inout) :: self
        class(qsys_env),          intent(inout) :: qenv
        class(string),            intent(in)    :: proj_local, outdir
        integer,                  intent(in)    :: box, nmics
        logical, optional,        intent(in)    :: skip
        type(qsys_async_job) :: new_job
        logical              :: empty
        empty = .false.
        if( present(skip) ) empty = skip
        self%n_extract_started = self%n_extract_started+1
        if( empty )then
            self%n_extract_done = self%n_extract_done+1
        else
            call start_extract(qenv,new_job,proj_local,outdir,box,self%n_extract_started,nmics)
        endif
        self%extract_jobs = [self%extract_jobs,new_job]
        self%extract_collected = [self%extract_collected,empty]
        call new_job%kill()
    end subroutine submit

    subroutine collect( self, iextract, proj_local, outdir, job_status )
        class(stream_mic_intake), intent(inout) :: self
        integer,                  intent(in)    :: iextract
        class(string),            intent(in)    :: proj_local, outdir
        integer,                  intent(out)   :: job_status
        type(project_rec) :: extracted_prec
        integer           :: imic
        job_status = ASYNC_JOB_IDLE
        if( self%extract_collected(iextract) ) return
        job_status = self%extract_jobs(iextract)%status()
        if( job_status /= ASYNC_JOB_DONE .and. job_status /= ASYNC_JOB_FAILED ) return
        self%extract_collected(iextract) = .true.
        self%n_extract_done = self%n_extract_done+1
        if( job_status == ASYNC_JOB_FAILED ) return
        call finish_extract(self%spproj_part,proj_local,outdir)
        do imic = 1, self%spproj_part%os_mic%get_noris()
            if( self%spproj_part%os_mic%get_int(imic, 'state') <= 0 ) cycle
            if( .not. self%spproj_part%os_mic%isthere(imic, 'nptcls') ) cycle
            if( self%spproj_part%os_mic%get_int(imic, 'nptcls') <= 0 ) cycle
            extracted_prec%id         = self%extracted_project_list%size() + 1
            extracted_prec%projname   = proj_local
            extracted_prec%micind     = imic
            extracted_prec%nptcls     = self%spproj_part%os_mic%get_int(imic, 'nptcls')
            extracted_prec%nptcls_sel = extracted_prec%nptcls
            extracted_prec%included   = .false.
            call self%extracted_project_list%push_back(extracted_prec)
        end do
    end subroutine collect

    subroutine start_extract( qenv, job, projfile, outdir, box, part, nmics )
        use simple_qsys_ctrl, only: PART_ENTRY_SUFFIX
        class(qsys_env),      intent(inout) :: qenv
        type(qsys_async_job), intent(inout) :: job
        class(string),        intent(in)    :: projfile, outdir
        integer,              intent(in)    :: box, part, nmics
        type(cmdline) :: cline
        type(string)  :: server_address
        server_address = qenv%get_persistent_worker_server_address()
        ! a part of the extraction: the worker's command, with no job history of its own
        call cline%set('prg',             'extract'//PART_ENTRY_SUFFIX)
        call cline%set('box',             box)
        call cline%set('nthr',            EXTRACT_NTHR)
        call cline%set('nparts',          1)
        call cline%set('part',            part)
        call cline%set('mkdir',           'no')
        call cline%set('dir',             '.')
        call cline%set('stream',          'yes')
        call cline%set('fromp',           1)
        call cline%set('top',             nmics)
        call cline%set('projfile',        projfile)
        call cline%set('worker_priority', 'high')
        if( server_address%strlen() > 0 ) call cline%set('worker_server', server_address)
        if( qenv%get_persistent_worker_nthr() > 0 ) call cline%set('worker_server_nthr', qenv%get_persistent_worker_nthr())
        call cline%printline()
        call job%start(qenv, cline, outdir, 'extract_'//int2str(part))
        call cline%kill
    end subroutine start_extract

    ! Re-reads the extracted project and rejects micrographs left without particles or box file.
    subroutine finish_extract( spproj, projfile, outdir )
        type(sp_project), intent(inout) :: spproj
        class(string),    intent(in)    :: projfile, outdir
        type(string) :: cwd
        integer      :: nrejected
        call simple_getcwd(cwd)
        call simple_chdir(outdir)
        call spproj%kill()
        call spproj%read(projfile)
        call reject_mics_without_particles(spproj%os_mic, nrejected)
        call spproj%write(projfile)
        call simple_chdir(cwd)
    end subroutine finish_extract

end module simple_stream_mic_intake
