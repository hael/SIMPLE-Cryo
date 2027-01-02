!@descr: freeze the first sufficient prefix of micrograph sets and solve its particle states
module simple_stream_stage_opening
use simple_core_module_api,        only: string, logfhandle, dp, simple_getcwd, simple_chdir, simple_mkdir, simple_rename,&
    &file_exists, dir_exists, simple_list_files_regexp, DIR_STREAM_COMPLETED, int2str, int2str_pad, real2str, &
    &STREAM_FINISHED_MARKER, find_ldim_nptcls, find_img_smpd, &
    &FINAL_STATE_FBODY, PPROC_SUFFIX, MRC_EXT, STDLEN
use simple_cmdline,                only: cmdline
use simple_parameters,             only: parameters
use simple_sp_project,             only: sp_project
use simple_stream_utils,           only: read_mic_source, publish_mic_sets
use simple_stream_job_sets,        only: set_number, RESOLVED_SETS
use simple_stream_mic_intake,      only: stream_mic_intake, EXTRACT_NTHR
use simple_stream_sigterm,         only: sigterm_received
use simple_qsys_env,               only: qsys_env
use simple_qsys_job_record,        only: set_aside_dir
use simple_qsys_async_job,         only: qsys_async_job, ASYNC_JOB_FAILED, ASYNC_JOB_DONE
use simple_projfile_utils,         only: merge_chunk_projfiles
use simple_syslib,                 only: fs_avail_bytes
use simple_defs_stream_commanders, only: OPENING_PER_STATE, OPENING_FLOOR, OPENING_MIN_MICS, OPENING_TARGET, NSTATES_PICKREFS,&
    &OPENING_LP, OPENING_STAGES, OPENING_SMALL_MASK
use simple_file_digest,            only: file_digest, files_digest
use simple_rnd,                    only: has_global_seed, rnd_run_seed
use omp_lib,                       only: omp_get_wtime
implicit none
public :: opening_states, next_states, reached_reconstruction
public :: stream_stage_opening, OPENING_FAILED, sufficient, read_populations, opening_start
private
#include "simple_local_flags.inc"

integer,          parameter :: READING = 1, EXTRACTING = 2, SOLVING = 3
integer,          parameter :: ACTIVE = 0, COMPLETE = 1, INSUFFICIENT = 2, OPENING_FAILED = 3, CANCELLED = 4
character(len=*), parameter :: TABLE = 'opening_states.txt'

type :: admitted_set
    type(string) :: source, project, folder
    integer      :: first, nmics, windows = 0
end type admitted_set

type :: stream_stage_opening
    type(parameters),        allocatable :: params
    type(qsys_env),          allocatable :: queue
    type(stream_mic_intake), allocatable :: intake
    type(qsys_async_job)                 :: solve
    type(admitted_set),      allocatable :: sets(:)
    type(string)                         :: cwd, work, root, message, settings, seed
    integer                              :: nstates = 0
    integer                              :: step = READING, outcome = ACTIVE, particles = 0, box = 0, polls = 0
    real                                 :: smpd = 0., mask = 0.
    real(dp)                             :: started, submitted
  contains
    procedure :: new
    procedure :: iterate
    procedure :: finished
    procedure :: finalize
    procedure :: kill
    procedure, private :: fail
    procedure, private :: ingest
    procedure, private :: gather
    procedure, private :: freeze
    procedure, private :: extract
    procedure, private :: reconcile
    procedure, private :: finish_attempt
    procedure :: solve_command
    procedure, private :: launch
    procedure, private :: report
    procedure, private :: remember
    procedure, private :: remember_files
    procedure, private :: complete_run
end type stream_stage_opening

contains

    subroutine new( self, cline, source, project )
        class(stream_stage_opening), intent(inout) :: self
        class(cmdline),              intent(inout) :: cline
        class(string),               intent(in)    :: source
        logical,                     intent(in)    :: project
        type(string)      :: aside
        character(len=32) :: seed
        integer           :: unit
        call self%kill()
        self%started = omp_get_wtime()
        allocate(self%params,self%intake,self%queue,self%sets(0))
        call self%params%new(cline)
        call simple_getcwd(self%cwd)
        self%work = self%cwd//'/opening_run'
        if( index(source%to_char()//'/',self%work%to_char()//'/') == 1 )then
            call self%fail('The source must be outside opening_run')
            return
        endif
        self%root = source
        if( project ) self%root = self%work//'/source'
        seed = 'unset'
        if( has_global_seed() ) write(seed,'(I0)') rnd_run_seed()
        self%seed = trim(seed)
        self%settings = source//' '//int2str(OPENING_PER_STATE)//' '//trim(seed)//' '//int2str(self%params%ncpus)//' '//trim(self%params%pcontrast)//&
            &' '//int2str(OPENING_FLOOR)//' '//int2str(OPENING_MIN_MICS)//' '//int2str(OPENING_TARGET)//&
            &' '//int2str(OPENING_STAGES)//' '//int2str(NSTATES_PICKREFS)//' '//real2str(OPENING_LP)//' '//real2str(OPENING_SMALL_MASK)
        ! Preserve earlier CPU receipts. An automatic request may resolve differently at each grid.
        if( self%params%mlx /= 'no' )then
            self%settings = self%settings//' mlx='//trim(self%params%mlx)//' ngpus='//int2str(self%params%ngpus)
        endif
        if( self%complete_run() )then
            self%outcome = COMPLETE
            self%message = 'EXISTING STATES VERIFIED'
            return
        endif
        if( dir_exists(self%work) .and. .not. file_exists(self%work//'/files') )then
            call self%fail('Unowned opening_run in output folder')
            return
        endif
        call set_aside_dir(self%work,aside)
        if( file_exists(TABLE) )then
            if( aside%strlen() == 0 )then
                call self%fail('Unowned opening_states.txt in output folder')
                return
            endif
            call simple_rename(string(TABLE),aside//'/'//TABLE)
        endif
        call simple_mkdir(self%work)
        open(newunit=unit,file=self%work%to_char()//'/files',action='write',status='new')
        write(unit,'(A)') self%settings%to_char()
        close(unit)
        if( project )then
            call self%remember(source)
            if( self%finished() ) return
            call publish_mic_sets(source,self%root)
            write(logfhandle,'(A,F10.3)') '>>> OPENING PUBLICATION (s) ',omp_get_wtime()-self%started
        endif
        call self%intake%new()
        call self%queue%new(self%params,1,stream=.true.,qsys_name=string('local'))
    end subroutine new

    subroutine iterate( self )
        class(stream_stage_opening), intent(inout) :: self
        integer :: status
        if( self%finished() .or. sigterm_received() ) return
        select case(self%step)
        case(READING)
            call self%ingest()
        case(EXTRACTING)
            call self%extract()
        case(SOLVING)
            status = self%solve%status()
            if( status == ASYNC_JOB_FAILED .or. status == ASYNC_JOB_DONE ) call self%finish_attempt(status)
        end select
        call flush(logfhandle)
        if( .not. self%finished() ) call sleep(1)
    end subroutine iterate

    pure logical function sufficient( m, p )
        integer, intent(in) :: m,p
        sufficient = p >= OPENING_TARGET .or. (m >= OPENING_MIN_MICS .and. p >= OPENING_FLOOR)
    end function sufficient

    subroutine ingest( self )
        class(stream_stage_opening), intent(inout) :: self
        type(string) :: source
        logical      :: settled, ok, finishing
        integer      :: m
        self%polls = self%polls+1
        call self%intake%discover(self%root,settled,ok)
        if( .not. ok )then
            call self%fail('Invalid resolved sets or project number')
            return
        endif
        finishing = file_exists(self%root//'/'//STREAM_FINISHED_MARKER)
        do while( .not. sigterm_received() )
            call self%intake%admit(finishing,settled,source,ok)
            if( .not. ok )then
                call self%fail('Published sets disagree with completed files')
                return
            endif
            if( source%strlen() == 0 ) exit
            call self%gather(source)
            if( self%finished() ) return
            m = self%intake%picker%count_mics()
            if( sufficient(m,self%particles) )then
                call self%freeze()
                return
            endif
            if( m >= OPENING_MIN_MICS )then
                if( self%particles == 0 )then
                    write(logfhandle,'(A)') '>>> ADDITIONAL MICROGRAPHS NEEDED UNKNOWN'
                else
                    write(logfhandle,'(A,I0)') '>>> ESTIMATED ADDITIONAL MICROGRAPHS ',&
                        &ceiling(real(m,dp)*(OPENING_FLOOR-self%particles)/self%particles)
                endif
            endif
        enddo
        if( .not. settled .or. sigterm_received() ) return
        if( self%particles > 0 )then
            call self%freeze()
        else
            self%outcome = INSUFFICIENT
            self%message = 'INSUFFICIENT INPUT'
        endif
    end subroutine ingest

    subroutine gather( self, source )
        class(stream_stage_opening), intent(inout) :: self
        class(string),               intent(in)    :: source
        type(admitted_set) :: batch
        type(sp_project)   :: part
        type(string)       :: error, name
        type(string), allocatable :: paths(:)
        integer  :: i, j, n, npaths
        real(dp) :: start, mid
        character(len=8), parameter :: INPUTS(*) = [character(len=8) :: 'intg','mic_diam','ctfdoc']
        start = omp_get_wtime()
        call self%remember(source)
        if( self%finished() ) return
        batch%source = source
        batch%first = self%intake%picker%count_mics()+1
        batch%folder = self%work//'/set'//int2str_pad(set_number(source),5)
        batch%project = batch%folder//'/set.simple'
        call simple_mkdir(batch%folder)
        associate(p => self%intake%spproj_part)
            call read_mic_source(source,p)
            n = p%os_mic%get_noris()
            batch%nmics = n
            allocate(paths(n*size(INPUTS)))
            npaths = 0
            do i=1,n
                if( self%smpd == 0. ) self%smpd = p%os_mic%get(i,'smpd')
                if( self%smpd <= 0. .or. abs(p%os_mic%get(i,'smpd')-self%smpd) > 1.e-5 )then
                    call self%fail('Inconsistent micrograph sampling')
                    return
                endif
                do j=1,size(INPUTS)
                    if( .not. p%os_mic%isthere(i,trim(INPUTS(j))) ) cycle
                    name = p%os_mic%get_str(i,trim(INPUTS(j)))
                    if( j > 1 .and. .not. file_exists(name) ) cycle
                    npaths = npaths+1
                    paths(npaths) = name
                enddo
            enddo
            if( n > 0 )then
                call self%remember_files(paths(:npaths))
                if( self%finished() ) return
                call simple_chdir(batch%folder)
                call self%intake%picker%gather(p,self%params%pcontrast,n,error=error)
                call simple_chdir(self%cwd)
                if( error%strlen() > 0 )then
                    call self%fail(error%to_char())
                    return
                endif
                part%os_mic = p%os_mic
                part%compenv = p%compenv
                call part%update_projinfo(batch%project)
                call part%write(batch%project)
                call part%kill()
            endif
            call p%kill()
        end associate
        self%sets = [self%sets,batch]
        mid = omp_get_wtime()
        call self%intake%picker%decide(self%particles)
        write(logfhandle,'(A,3I9,A,2F10.4)') '>>> SET, MICROGRAPHS, WINDOWS ',set_number(source),&
            &self%intake%picker%count_mics(),self%particles,' GATHER AND DECIDE (s) ',mid-start,omp_get_wtime()-mid
    end subroutine gather

    subroutine freeze( self )
        class(stream_stage_opening), intent(inout) :: self
        type(string) :: path, name
        integer      :: i,j,unit
        real(dp)     :: start
        start = omp_get_wtime()
        self%box = self%intake%picker%get_box()
        self%mask = self%intake%picker%get_mskdiam()
        write(logfhandle,'(A,I0,A,F10.3)') '>>> OPENING POLLS ',self%polls,' THROUGH CLOSE (s) ',start-self%started
        path = self%work//'/chunk.txt'
        open(newunit=unit,file=path%to_char(),status='new',action='write')
        write(unit,'(A,5L2,3I10,2F12.5)') 'bins box m p sampling mask ',self%intake%picker%get_accepted_bins(),&
            &self%box,self%intake%picker%count_mics(),self%particles,self%smpd,self%mask
        do i=1,size(self%sets)
            if( sigterm_received() ) exit
            associate(b => self%sets(i),p => self%intake%spproj_part)
                write(unit,'(A,I0,1X,A)') 'set ',set_number(b%source),b%source%to_char()
                if( b%nmics == 0 ) cycle
                call p%read(b%project)
                do j=1,b%nmics
                    name = p%os_mic%get_str(j,'intg')
                    b%windows = b%windows+self%intake%picker%expected(b%first+j-1)
                    write(unit,'(I0,1X,I0,1X,A)') j,self%intake%picker%expected(b%first+j-1),name%to_char()
                enddo
                call simple_chdir(b%folder)
                call self%intake%picker%write_boxes(p,b%first)
                call simple_chdir(self%cwd)
                call p%kill()
            end associate
        enddo
        close(unit)
        if( sigterm_received() ) return
        call self%remember(path)
        if( .not. sufficient(self%intake%picker%count_mics(),self%particles) )then
            call self%remember(self%root//'/'//STREAM_FINISHED_MARKER)
        endif
        if( file_exists(self%root//'/'//RESOLVED_SETS) ) call self%remember(self%root//'/'//RESOLVED_SETS)
        write(logfhandle,'(A,F10.3)') '>>> OPENING BOXES (s) ',omp_get_wtime()-start
        self%step = EXTRACTING
        self%submitted = omp_get_wtime()
    end subroutine freeze

    subroutine extract( self )
        class(stream_stage_opening), intent(inout) :: self
        integer    :: i,n,status
        integer(8) :: required
        required = 12_8*self%particles*self%box*self%box
        associate(a => self%intake)
            do i=1,a%n_extract_started
                if( a%extract_collected(i) ) cycle
                call a%collect(i,self%sets(i)%project,self%sets(i)%folder,status)
                if( status == ASYNC_JOB_FAILED )then
                    call self%fail('Extraction failed for '//self%sets(i)%source%to_char())
                    return
                endif
                if( status /= ASYNC_JOB_DONE ) cycle
                if( a%spproj_part%os_ptcl2D%count_state_gt_zero() /= self%sets(i)%windows )then
                    call self%fail('Extraction count differs for '//self%sets(i)%source%to_char())
                    return
                endif
                call a%spproj_part%kill()
            enddo
            do while( a%n_extract_started < size(self%sets) )
                if( sigterm_received() ) return
                if( a%n_extract_started-a%n_extract_done >= self%params%ncpus/EXTRACT_NTHR ) return
                i = a%n_extract_started+1
                associate(b => self%sets(i))
                    n = 0
                    if( b%windows > 0 )then
                        if( fs_avail_bytes(self%work) < required )then
                            call self%fail('Cannot verify space for three copies of the extracted stacks')
                            return
                        endif
                        call a%spproj_part%read_segment('mic',b%project)
                        n = a%spproj_part%os_mic%get_noris()
                        call a%spproj_part%kill()
                    endif
                    call a%submit(self%queue,b%project,b%folder,self%box,n,skip=b%windows == 0)
                end associate
            enddo
            if( a%n_extract_done < size(self%sets) ) return
        end associate
        write(logfhandle,'(A,F10.3)') '>>> OPENING EXTRACTION (s) ',omp_get_wtime()-self%submitted
        call self%reconcile()
        self%nstates = opening_states(self%particles)
        if( .not. self%finished() .and. .not. sigterm_received() ) call self%launch()
    end subroutine extract

    subroutine reconcile( self )
        class(stream_stage_opening), intent(inout) :: self
        type(sp_project) :: merged
        type(string), allocatable :: projects(:)
        integer  :: i
        real(dp) :: start
        start = omp_get_wtime()
        projects = pack(self%sets%project,self%sets%windows > 0)
        if( size(projects) == 0 .or. self%particles < 1 )then
            call self%fail('Insufficient extraction after close')
            return
        endif
        do i=1,size(projects)
            if( .not. file_exists(projects(i)) )then
                call self%fail('Missing extraction '//projects(i)%to_char())
                return
            endif
        enddo
        call merged%read_non_data_segments(projects(1))
        call merged%update_projinfo(self%work//'/merged.simple')
        call merge_chunk_projfiles(projects,self%work,merged,projname_out=string('merged'),update_classno=.false.)
        if( .not. valid_merge(self,merged) ) call self%fail('Merged particles differ from frozen micrographs or windows')
        call merged%kill()
        if( .not. self%finished() ) call self%remember(self%work//'/merged.simple')
        write(logfhandle,'(A,F10.3)') '>>> OPENING MERGE AND CHECK (s) ',omp_get_wtime()-start
    end subroutine reconcile

    logical function valid_merge( self, p )
        use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
        class(stream_stage_opening), intent(inout) :: self
        type(sp_project),            intent(inout) :: p
        character(len=8), parameter :: OPTICS(*)   = [character(len=8) :: 'kv','cs','fraca','smpd']
        character(len=8), parameter :: CTF_KEYS(*) = [character(len=8) :: 'dfx','dfy','angast']
        type(string) :: name, stack
        type(string), allocatable :: paths(:)
        integer,      allocatable :: corners(:,:)
        integer :: i,j,k,m,n,s,idx,dims(3),nimg
        real    :: val
        valid_merge = .false.
        associate(a => p%os_ptcl2D,b => p%os_ptcl3D,mic => p%os_mic,stk => p%os_stk)
            if( a%get_noris() /= self%particles .or. b%get_noris() /= self%particles ) return
            if( a%count_state_gt_zero() /= self%particles .or. b%count_state_gt_zero() /= self%particles ) return
            if( mic%get_noris() /= stk%get_noris() ) return
            allocate(paths(2*stk%get_noris()))
            idx = 0
            s = 0
            do m=1,self%intake%picker%count_mics()
                call self%intake%picker%windows(m,name,corners)
                n = size(corners,2)
                if( n == 0 ) cycle
                s = s+1
                if( s > stk%get_noris() ) return
                if( mic%get_state(s) <= 0 .or. stk%get_state(s) <= 0 ) return
                if( mic%get_str(s,'intg') /= name ) return
                if( mic%get_int(s,'nptcls') /= n .or. stk%get_int(s,'nptcls') /= n ) return
                if( stk%get_int(s,'fromp') /= idx+1 .or. stk%get_int(s,'top') /= idx+n ) return
                if( mic%get_str(s,'ctf') /= 'yes' .or. stk%get_str(s,'ctf') /= 'yes' ) return
                do k=1,size(OPTICS)
                    if( .not. mic%isthere(s,trim(OPTICS(k))) .or. .not. stk%isthere(s,trim(OPTICS(k))) ) return
                    if( abs(mic%get(s,trim(OPTICS(k)))-stk%get(s,trim(OPTICS(k)))) > 1.e-5 ) return
                enddo
                if( abs(stk%get(s,'smpd')-self%smpd) > 1.e-5 ) return
                stack = stk%get_str(s,'stk')
                if( .not. file_exists(stack) ) return
                call find_ldim_nptcls(stack,dims,nimg)
                if( any(dims(:2) /= self%box) .or. nimg /= n ) return
                paths(2*s-1) = stack
                paths(2*s)   = mic%get_str(s,'boxfile')
                do j=1,n
                    i = idx+j
                    if( a%get_int(i,'stkind') /= s .or. b%get_int(i,'stkind') /= s ) return
                    if( a%get_int(i,'indstk') /= j .or. b%get_int(i,'indstk') /= j ) return
                    if( any([a%get_int(i,'xpos'),a%get_int(i,'ypos')] /= corners(:,j)) ) return
                    if( any([b%get_int(i,'xpos'),b%get_int(i,'ypos')] /= corners(:,j)) ) return
                    do k=1,size(CTF_KEYS)
                        val = a%get(i,trim(CTF_KEYS(k)))
                        if( .not. ieee_is_finite(val) ) return
                        if( k < 3 .and. val <= 0. ) return
                        if( abs(b%get(i,trim(CTF_KEYS(k)))-val) > 1.e-5 ) return
                    enddo
                enddo
                idx = idx+n
            enddo
            valid_merge = idx == self%particles .and. s == stk%get_noris()
            if( valid_merge ) call self%remember_files(paths)
        end associate
    end function valid_merge

    pure real function opening_start( mask )
        real, intent(in) :: mask
        opening_start = merge(OPENING_LP,0.,mask < OPENING_SMALL_MASK)
    end function opening_start

    pure integer function opening_states( particles ) result( n )
        integer, intent(in) :: particles
        n = 0
        if( particles > 0 ) n = max(1,min(NSTATES_PICKREFS,particles/OPENING_PER_STATE))
    end function opening_states

    ! Only the last, all-particle assignment can trigger a retry. Reduce by
    ! one each time, so an imbalanced split still gets a chance at two states.
    pure integer function next_states( populations ) result( n )
        integer, intent(in) :: populations(:)
        n = size(populations)
        if( n > 1 .and. any(populations < OPENING_PER_STATE) ) n = n-1
    end function next_states

    ! A failed native reconstruction can still leave a complete assignment.
    ! Require the transition after that pass, never just a stage snapshot.
    logical function reached_reconstruction( path, nstates, particles )
        class(string), intent(in) :: path
        integer,       intent(in) :: nstates, particles
        character(len=512) :: line
        integer            :: unit,ios
        logical            :: assigning, covered
        character(len=:), allocatable :: coverage
        reached_reconstruction = .false.
        assigning = .false.
        covered = .false.
        coverage = '>>> SOLVE3D ASSIGNMENT COVERAGE NSTATES='//int2str(nstates)//' UPDATED/ACTIVE/MISSING: '//&
            &int2str(particles)//'/'//int2str(particles)//'/0'
        open(newunit=unit,file=path%to_char(),action='read',status='old',iostat=ios)
        if( ios /= 0 ) return
        do
            read(unit,'(A)',iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line,'>>> SOLVE3D MULTISTATE FINAL ASSIGNMENT ') == 1 ) assigning = .true.
            if( assigning .and. trim(line) == coverage ) covered = .true.
            if( covered .and. trim(line) == '>>> RECONSTRUCTION AT ORIGINAL SAMPLING' )then
                reached_reconstruction = .true.
                exit
            endif
        enddo
        close(unit)
    end function reached_reconstruction

    subroutine finish_attempt( self, status )
        class(stream_stage_opening), intent(inout) :: self
        integer,                     intent(in)    :: status
        type(sp_project) :: final
        type(string)     :: path,logfile
        integer, allocatable :: states(:),projs(:)
        integer :: s,unit,n,pop(self%nstates)
        logfile = self%solve%get_log()
        if( status == ASYNC_JOB_FAILED )then
            if( self%nstates == 1 .or. .not. reached_reconstruction(logfile,self%nstates,self%particles) )then
                call self%fail('solve3D failed, see '//logfile%to_char())
                return
            endif
        endif
        path = self%solve%get_dir()//'/1_solve3D/merged.simple'
        if( .not. file_exists(path) )then
            call self%fail('Missing final assignment '//path%to_char())
            return
        endif
        call final%read_segment('ptcl3D',path)
        states = final%os_ptcl3D%get_all_asint('state')
        if( final%os_ptcl3D%isthere('proj') ) projs = final%os_ptcl3D%get_all_asint('proj')
        call final%kill()
        if( size(states) /= self%particles .or. any(states < 1) .or. any(states > self%nstates) )then
            call self%fail('Invalid final assignment')
            return
        endif
        do s=1,self%nstates
            pop(s) = count(states == s)
        enddo
        n = next_states(pop)
        open(newunit=unit,file=self%work%to_char()//'/attempts.txt',status='unknown',position='append',action='write')
        write(unit,'(*(G0,1X))') 'nstates',self%nstates,'native_success',status == ASYNC_JOB_DONE,'seconds',&
            &omp_get_wtime()-self%submitted,'final_counts',pop
        close(unit)
        write(logfhandle,'(A,*(1X,I0))') '>>> OPENING FINAL STATE COUNTS',pop
        if( n < self%nstates )then
            if( sigterm_received() ) return
            write(logfhandle,'(A,I0)') '>>> RETRYING THE SAME PARTICLES WITH STATES ',n
            self%nstates = n
            call self%launch()
        else if( status == ASYNC_JOB_FAILED )then
            call self%fail('Final reconstruction failed, see '//logfile%to_char())
        else
            call self%remember(self%work//'/attempts.txt')
            if( .not. self%finished() ) call self%report(states,projs,pop)
        endif
    end subroutine finish_attempt

    ! Every attempt plans its own workers, including after a reduction in the state count.
    subroutine solve_command( self, cline )
        class(stream_stage_opening), intent(in)    :: self
        class(cmdline),              intent(inout) :: cline
        call cline%set('prg','solve3D')
        call cline%set('projfile',self%work//'/merged.simple')
        call cline%set('nstates',self%nstates)
        call cline%set('nstages',OPENING_STAGES)
        call cline%set('balance','none')
        call cline%set('pgrp','c1')
        call cline%set('mskdiam',self%mask)
        call cline%set('lpstop',OPENING_LP)
        if( opening_start(self%mask) > 0. ) call cline%set('lpstart',opening_start(self%mask))
        call cline%set('nparts',0)
        call cline%set('ncpus',self%params%ncpus)
        call cline%set('mlx',trim(self%params%mlx))
        if( self%params%ngpus >= 0 ) call cline%set('ngpus',self%params%ngpus)
        call cline%set('print_states','yes')
    end subroutine solve_command

    subroutine launch( self )
        class(stream_stage_opening), intent(inout) :: self
        type(cmdline) :: cline
        call self%solve_command(cline)
        call cline%printline()
        self%submitted = omp_get_wtime()
        call self%solve%start(self%queue,cline,self%work//'/solve_'//int2str(self%nstates),'solve3D')
        call cline%kill()
        self%step = SOLVING
    end subroutine launch

    subroutine remember( self, path )
        class(stream_stage_opening), intent(inout) :: self
        class(string),               intent(in)    :: path
        type(string) :: single(1)
        single(1) = path
        call self%remember_files(single)
    end subroutine remember

    ! Hash concurrently, then record the first failure or append in source order.
    subroutine remember_files( self, paths )
        class(stream_stage_opening), intent(inout) :: self
        type(string),                intent(in)    :: paths(:)
        integer    :: unit,i
        integer(8) :: digests(size(paths))
        if( size(paths) == 0 ) return
        call opening_digests(paths,digests)
        do i=1,size(paths)
            if( digests(i) /= 0 ) cycle
            call self%fail('Cannot verify '//paths(i)%to_char())
            return
        enddo
        open(newunit=unit,file=self%work%to_char()//'/files',action='write',status='old',position='append')
        do i=1,size(paths)
            write(unit,'(Z16.16,1X,A)') digests(i),paths(i)%to_char()
        enddo
        close(unit)
    end subroutine remember_files

    subroutine opening_digests( paths, digests )
        type(string), intent(in)  :: paths(:)
        integer(8),   intent(out) :: digests(:)
        integer :: i
        if( size(paths) == 1 )then
            digests(1) = file_digest(paths(1))
            return
        endif
        call files_digest(paths,digests)
        ! A name too long for the concurrent reader can still be read alone.
        do i=1,size(paths)
            if( digests(i) == 0 ) digests(i) = file_digest(paths(i))
        enddo
    end subroutine opening_digests

    ! The seal binds the table to the inputs, settings and products recorded as
    ! they were consumed. Recheck their contents before trusting a previous run.
    logical function complete_run( self )
        class(stream_stage_opening), intent(in) :: self
        character(len=8192) :: line
        integer, parameter :: BATCH = 128
        integer      :: unit,ios,n,all_sets,i,verified
        integer(8)   :: a,b,expected(BATCH),actual(BATCH)
        type(string) :: paths(BATCH)
        type(string) :: path
        type(string), allocatable :: files(:)
        complete_run = .false.
        if( .not. file_exists(TABLE) ) return
        open(newunit=unit,file=self%work%to_char()//'/seal',status='old',action='read',iostat=ios)
        if( ios /= 0 ) return
        read(unit,'(2Z16,I12)',iostat=ios) a,b,all_sets
        close(unit)
        if( ios /= 0 ) return
        if( a == 0 .or. b == 0 ) return
        if( all_sets > 0 )then
            call simple_list_files_regexp(self%root//'/'//DIR_STREAM_COMPLETED,'\.simple$',files)
            if( .not. allocated(files) ) return
            if( size(files) /= all_sets ) return
        endif
        path = self%work//'/files'
        if( file_digest(path) /= a .or. file_digest(string(TABLE)) /= b ) return
        open(newunit=unit,file=path%to_char(),status='old',action='read',iostat=ios)
        if( ios /= 0 ) return
        read(unit,'(A)',iostat=ios) line
        if( ios == 0 .and. trim(line) == self%settings%to_char() )then
            ! Bound the reader's duplicate-name search even on long sparse feeds.
            verified = 0
            do
                n = 0
                do i=1,BATCH
                    read(unit,'(A)',iostat=ios) line
                    if( ios /= 0 ) exit
                    read(line,'(Z16)',iostat=ios) expected(i)
                    if( ios /= 0 ) exit
                    paths(i) = trim(line(18:))
                    n = i
                enddo
                if( n > 0 )then
                    call opening_digests(paths(:n),actual(:n))
                    if( any(actual(:n) == 0) .or. any(actual(:n) /= expected(:n)) ) exit
                    verified = verified+n
                endif
                if( ios /= 0 )then
                    complete_run = is_iostat_end(ios) .and. verified > 0
                    exit
                endif
            enddo
        endif
        close(unit)
    end function complete_run

    subroutine fail( self, reason )
        class(stream_stage_opening), intent(inout) :: self
        character(len=*),            intent(in)    :: reason
        self%message = trim(reason)
        self%outcome = OPENING_FAILED
    end subroutine fail

    logical function finished( self )
        class(stream_stage_opening), intent(in) :: self
        finished = self%outcome /= ACTIVE
    end function finished

    subroutine finalize( self )
        class(stream_stage_opening), intent(inout) :: self
        if( .not. self%finished() )then
            self%outcome = CANCELLED
            self%message = 'CANCELLED'
        endif
        if( self%outcome == CANCELLED .or. self%outcome == OPENING_FAILED )then
            call self%intake%cancel()
            call self%solve%cancel()
        endif
        write(logfhandle,'(A,A,A,F10.3)') '>>> OPENING ',self%message%to_char(),' TOTAL (s) ',omp_get_wtime()-self%started
    end subroutine finalize

    subroutine kill( self )
        class(stream_stage_opening), intent(inout) :: self
        call self%solve%kill()
        if( allocated(self%queue) )then
            call self%queue%kill()
            deallocate(self%queue)
        endif
        if( allocated(self%intake) )then
            call self%intake%kill()
            deallocate(self%intake)
        endif
        if( allocated(self%params) ) deallocate(self%params)
        if( allocated(self%sets) ) deallocate(self%sets)
        self%step = READING
        self%outcome = ACTIVE
        self%particles = 0
        self%polls = 0
        self%smpd = 0.
        self%mask = 0.
        self%box = 0
    end subroutine kill

    subroutine report( self, states, projs, final_counts )
        use simple_solve3D_manifest, only: solve3D_manifest, solve3D_stage_record, MANIFEST_FNAME
        use simple_refine3D_fnames,  only: refine3D_state_vol_fbody
        use simple_defs_solve3D,     only: FINAL_FSC_SUFFIX
        use simple_final_halfmaps,   only: final_fsc_valid
        use simple_image,            only: image
        use simple_image_bin,        only: image_bin
        class(stream_stage_opening), intent(inout) :: self
        integer,                     intent(in)    :: states(:)
        integer, allocatable,        intent(in)    :: projs(:)
        integer,                     intent(in)    :: final_counts(:)
        real, parameter :: SHAPE_LP = 20.
        type(solve3D_manifest)     :: manifest
        type(solve3D_stage_record) :: band
        type(image)                :: vol
        type(image_bin)            :: mask
        character(len=32)          :: count_text
        type(string)               :: dir, tmp, path, labels, map, fsc, kind, tag, coverage, evidence, stem
        character(len=STDLEN)      :: why
        integer                    :: ios,unit,k,s,pop(self%nstates),dims(3),nimg,ncc,ndirs
        integer(8)                 :: files_hash,table_hash,bytes
        real                       :: lp,smpd,radius,dominant
        real(dp)                   :: start
        logical                    :: last
        start = omp_get_wtime()
        dir = self%solve%get_dir()//'/1_solve3D'
        path = dir//'/'//MANIFEST_FNAME
        call self%remember(path)
        if( self%finished() ) return
        call manifest%read(path,ios,why)
        if( ios /= 0 )then
            call self%fail('Invalid solve3D manifest '//trim(why))
            return
        endif
        if( manifest%get_last_stage() /= OPENING_STAGES .or. manifest%get_nstates() /= self%nstates .or. &
            &manifest%get_box() /= self%box .or. abs(manifest%get_smpd()-self%smpd) > 1.e-4 )then
            call self%fail('Inconsistent solve3D schedule or sampling')
            return
        endif
        tmp = self%work//'/states.tmp'
        open(newunit=unit,file=tmp%to_char(),status='replace',action='write')
        write(unit,'(A)') 'run chunk seed stage state lp_A crop_px crop_A_per_px map_px map_A_per_px mask_A kind map labels '//&
            &'population shape_lp_A radius_px components dominant_fraction distinct_proj reconstructed fsc crossing_0143 resolution_A'
        stages: do k=1,OPENING_STAGES+1
            if( sigterm_received() ) exit
            last = k > OPENING_STAGES
            coverage = 'NA'
            if( last )then
                tag = 'final'
                kind = 'final_display'
                labels = dir//'/merged.simple'
                call self%remember(labels)
                if( self%finished() ) exit
                pop = final_counts
                band%box_crop = self%box
                band%smpd_crop = self%smpd
                lp = OPENING_LP
            else
                tag = int2str(k)
                kind = 'stage_display'
                band = manifest%get_stage(k)
                lp = band%lp_emitted
                if( lp < OPENING_LP-0.001 .or. lp > 15.001 .or. band%lpstop_emitted < OPENING_LP-0.001 .or. &
                    &band%lpstop_emitted > 15.001 .or. (k == OPENING_STAGES .and. abs(lp-OPENING_LP) > 0.001) )then
                    call self%fail('Unexpected emitted band at stage '//int2str(k))
                    exit
                endif
                if( self%nstates == 1 )then
                    labels = 'NA'
                    pop = -1
                else
                    labels = dir//'/states_stage'//int2str(k)//'.txt'
                    if( .not. read_populations(labels,self%particles,pop) )then
                        call self%fail('Missing or invalid labels at stage '//int2str(k))
                        exit
                    endif
                    call self%remember(labels)
                    if( self%finished() ) exit
                endif
            endif
            do s=1,self%nstates
                if( sigterm_received() ) exit stages
                count_text = 'NA'
                if( pop(s) >= 0 ) write(count_text,'(I0)') pop(s)
                coverage = 'NA'
                evidence = 'NA NA NA'
                if( last )then
                    kind = 'final_display'
                    stem = dir//'/'//FINAL_STATE_FBODY//int2str_pad(s,2)
                    map = stem//PPROC_SUFFIX//MRC_EXT
                    if( .not. file_exists(map) )then
                        map = stem//MRC_EXT
                        kind = 'final_average'
                    endif
                    if( allocated(projs) )then
                        ndirs = direction_count(states,projs,s)
                        if( ndirs > 0 ) coverage = int2str(ndirs)
                    endif
                    fsc = stem//FINAL_FSC_SUFFIX
                    if( file_exists(fsc) )then
                        if( .not. final_fsc_valid(dir,s,self%box,self%smpd) )then
                            call self%fail('Invalid final FSC for state '//int2str(s))
                            exit stages
                        endif
                        call self%remember(fsc)
                        evidence = fsc//' '//crossing(fsc)
                    else
                        evidence = 'NA missing NA'
                    endif
                else
                    if( pop(s) == 0 )then
                        write(unit,'(*(G0,1X))') trim(manifest%get_run_id()),'opening_run/chunk.txt',self%seed%to_char(),&
                            &tag%to_char(),s,lp,band%box_crop,band%smpd_crop,'NA NA',self%mask,'empty NA',labels%to_char(),&
                            &'0 NA NA NA NA NA NA NA NA NA'
                        cycle
                    endif
                    map = dir//'/'//refine3D_state_vol_fbody(s)//'_stage'//int2str_pad(k,2)//PPROC_SUFFIX//MRC_EXT
                endif
                call self%remember(map)
                if( self%finished() ) exit stages
                inquire(file=map%to_char(),size=bytes)
                if( bytes < 1024 )then
                    call self%fail('Truncated map '//map%to_char())
                    exit stages
                endif
                call find_ldim_nptcls(map,dims,nimg)
                smpd = find_img_smpd(map)
                if( smpd <= 0. .or. any(dims /= dims(1)) .or. dims(1) < 2 .or. bytes < 1024+4_8*dims(1)**3 )then
                    call self%fail('Invalid map geometry '//map%to_char())
                    exit stages
                endif
                radius = self%mask/(2.*smpd)
                call vol%new(dims,smpd)
                call vol%read(map)
                call mask%vol_shape_descr(vol,SHAPE_LP,radius,ncc,tag='_opening_'//tag%to_char()//'_'//int2str(s),&
                    &dominant_frac=dominant)
                call mask%kill_bimg()
                call vol%kill()
                write(unit,'(*(G0,1X))') trim(manifest%get_run_id()),'opening_run/chunk.txt',self%seed%to_char(),&
                    &tag%to_char(),s,lp,band%box_crop,band%smpd_crop,dims(1),smpd,self%mask,kind%to_char(),&
                    &map%to_char(),labels%to_char(),trim(count_text),SHAPE_LP,radius,ncc,dominant,coverage%to_char(),'NA',evidence%to_char()
            enddo
        enddo stages
        close(unit)
        call manifest%kill()
        if( self%finished() .or. sigterm_received() ) return
        files_hash = file_digest(self%work//'/files')
        table_hash = file_digest(tmp)
        if( files_hash == 0 .or. table_hash == 0 )then
            call self%fail('Cannot verify opening table')
            return
        endif
        open(newunit=unit,file=self%work%to_char()//'/seal',status='new',action='write')
        write(unit,'(2Z16.16,I12)') files_hash,table_hash,&
            &merge(0,size(self%sets),sufficient(self%intake%picker%count_mics(),self%particles))
        close(unit)
        call simple_rename(tmp,string(TABLE))
        self%outcome = COMPLETE
        self%message = 'STATES WRITTEN'
        write(logfhandle,'(A,F10.3)') '>>> OPENING STATE TABLE (s) ',omp_get_wtime()-start
    end subroutine report

    logical function read_populations( labels, n, pop )
        class(string), intent(in)  :: labels
        integer,       intent(in)  :: n
        integer,       intent(out) :: pop(:)
        integer :: i,s,ios,unit
        read_populations = .false.
        pop = 0
        open(newunit=unit,file=labels%to_char(),status='old',action='read',iostat=ios)
        if( ios /= 0 ) return
        do i=1,n
            read(unit,*,iostat=ios) s
            if( ios /= 0 ) exit
            if( s < 1 .or. s > size(pop) ) exit
            pop(s) = pop(s)+1
        enddo
        if( i > n )then
            read(unit,*,iostat=ios) s
            read_populations = is_iostat_end(ios)
        endif
        close(unit)
    end function read_populations

    integer function direction_count( states, projs, state ) result( n )
        integer, intent(in) :: states(:),projs(:),state
        logical, allocatable :: seen(:)
        integer :: i
        n = 0
        if( size(projs) /= size(states) ) return
        allocate(seen(max(0,maxval(projs))),source=.false.)
        do i=1,size(states)
            if( states(i) == state .and. projs(i) > 0 ) seen(projs(i)) = .true.
        enddo
        n = count(seen)
    end function direction_count

    ! Use the native half-map report's own crossing and censor a crossing
    ! at or beyond the solve's requested band.
    function crossing( path ) result( evidence )
        class(string), intent(in) :: path
        type(string)       :: evidence
        character(len=512) :: line
        character(len=32)  :: flag
        integer            :: unit,ios
        real               :: value
        evidence = 'missing NA'
        open(newunit=unit,file=path%to_char(),status='old',action='read')
        do
            read(unit,'(A)',iostat=ios) line
            if( ios /= 0 ) exit
            if( index(line,'# FSC0.143=') /= 1 ) cycle
            read(line(12:),*,iostat=ios) flag,value
            if( ios /= 0 ) exit
            if( flag == 'through_nyquist' .or. value <= OPENING_LP )then
                evidence = 'band_limited NA'
            else if( flag == 'crossed' )then
                evidence = 'crossed '//real2str(value)
            endif
            exit
        enddo
        close(unit)
    end function crossing

end module simple_stream_stage_opening
