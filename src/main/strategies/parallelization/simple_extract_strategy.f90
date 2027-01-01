!@descr: extract execution strategies: shared memory and distributed master
! Strategy pattern for extract
!
! Hook-less, strategy-heavy, no separate common module.
!
module simple_extract_strategy
use simple_commanders_api
use simple_parameters,         only: parameters
use simple_cmdline,            only: cmdline
use simple_qsys_env,           only: qsys_env
use simple_sp_project,         only: sp_project
use simple_imgarr_utils,       only: dealloc_imgarr
use simple_image,              only: window_inside
use simple_particle_extractor, only: ptcl_extractor
implicit none

public :: extract_strategy
public :: extract_inmem_strategy
public :: extract_distr_strategy
public :: create_extract_strategy
public :: run_pick_extract
public :: extract_box_fault, mic_geometry_fault
private

#include "simple_local_flags.inc"

integer, parameter :: MIN_EXTRACT_BOX = 26    ! the smallest box the parameters accept: no program reads a smaller stack
real,    parameter :: SMPD_REL_TOL    = 1.e-4 ! samplings of one job agree to this share; slack for the rows' rounding

! --------------------------------------------------------------------
! Strategy interface
! --------------------------------------------------------------------
type, abstract :: extract_strategy
  contains
    procedure(init_interface),           deferred :: initialize
    procedure(exec_interface),           deferred :: execute
    procedure(finalize_interface),       deferred :: finalize_run
    procedure(cleanup_interface),        deferred :: cleanup
    procedure(endmsg_interface),         deferred :: end_message
end type extract_strategy

! Shared-memory / distributed-worker strategy
type, extends(extract_strategy) :: extract_inmem_strategy
  contains
    procedure :: initialize     => inmem_initialize
    procedure :: execute        => inmem_execute
    procedure :: finalize_run   => inmem_finalize_run
    procedure :: cleanup        => inmem_cleanup
    procedure :: end_message    => inmem_end_message
end type extract_inmem_strategy

! Distributed-master strategy
type, extends(extract_strategy) :: extract_distr_strategy
    type(sp_project)          :: spproj
    type(qsys_env)            :: qenv
    type(chash)               :: job_descr
    type(string), allocatable :: boxfiles(:)
    integer                   :: nmics_tot = 0
  contains
    procedure :: initialize     => distr_initialize
    procedure :: execute        => distr_execute
    procedure :: finalize_run   => distr_finalize_run
    procedure :: cleanup        => distr_cleanup
    procedure :: end_message    => distr_end_message
end type extract_distr_strategy

abstract interface

    subroutine init_interface(self, params, cline)
        import :: extract_strategy, parameters, cmdline
        class(extract_strategy), intent(inout) :: self
        type(parameters),        intent(inout) :: params
        class(cmdline),          intent(inout) :: cline
    end subroutine init_interface

    subroutine exec_interface(self, params, cline)
        import :: extract_strategy, parameters, cmdline
        class(extract_strategy), intent(inout) :: self
        type(parameters),        intent(inout) :: params
        class(cmdline),          intent(inout) :: cline
    end subroutine exec_interface

    subroutine finalize_interface(self, params, cline)
        import :: extract_strategy, parameters, cmdline
        class(extract_strategy), intent(inout) :: self
        type(parameters),        intent(in)    :: params
        class(cmdline),          intent(inout) :: cline
    end subroutine finalize_interface

    subroutine cleanup_interface(self, params, cline)
        import :: extract_strategy, parameters, cmdline
        class(extract_strategy), intent(inout) :: self
        type(parameters),        intent(in)    :: params
        class(cmdline),          intent(inout) :: cline
    end subroutine cleanup_interface

    function endmsg_interface(self) result(msg)
        import :: extract_strategy
        class(extract_strategy), intent(in) :: self
        character(len=:), allocatable :: msg
    end function endmsg_interface
end interface

! a run of extraction over a project's micrographs: the extractor, the windows' buffers, the stacks' box and sampling,
! and the particles written so far
type :: mic_extraction
    private
    type(ptcl_extractor)     :: extractor
    type(image), allocatable :: imgs(:)     ! a micrograph's windows
    type(image)              :: micrograph  ! a micrograph read from its file
    type(string)             :: output_dir
    integer                  :: ldim(3) = 0 ! the micrographs' size
    integer                  :: stk_box     = 0, iptcl_glob = 0
    real                     :: stk_smpd    = 0.
    logical                  :: l_box_given = .false., l_native = .false., l_stk_known = .false.
  contains
    procedure :: new     => new_mic_extraction
    procedure :: extract => extract_mic
    procedure :: kill    => kill_mic_extraction
end type mic_extraction

! a micrograph's picks as its picker wrote them: x, y, box, box a column
type :: mic_picks
    integer, allocatable :: boxes(:,:)
end type mic_picks

contains

    ! --------------------------------------------------------------------
    ! Factory
    ! --------------------------------------------------------------------
    function create_extract_strategy(cline) result(strategy)
        class(cmdline), intent(in) :: cline
        class(extract_strategy), allocatable :: strategy
        logical :: is_master
        ! Same heuristic as other refactors:
        ! distributed master when nparts defined but no explicit worker range/part.
        is_master = cline%defined('nparts') .and. (.not.cline%defined('part')) &
                   .and. (.not.cline%defined('fromp')) .and. (.not.cline%defined('top'))
        if( is_master )then
            allocate(extract_distr_strategy :: strategy)
            if( L_VERBOSE_GLOB ) write(logfhandle,'(A)') '>>> DISTRIBUTED EXTRACT (MASTER)'
        else
            allocate(extract_inmem_strategy :: strategy)
            if( L_VERBOSE_GLOB ) write(logfhandle,'(A)') '>>> EXTRACT (SHARED-MEMORY / WORKER)'
        endif
    end function create_extract_strategy

    ! Helper used by the distributed master for mapping mic->box from dir_box listing
    type(string) function boxfile_from_mic_impl(mic, boxfiles) result(boxfile)
        class(string), intent(in) :: mic
        type(string),  intent(in) :: boxfiles(:)
        type(string) :: box_from_mic
        integer      :: ibox
        boxfile = NIL
        if( size(boxfiles) == 0 ) return
        box_from_mic = fname_new_ext(basename(mic), 'box')
        do ibox = 1, size(boxfiles)
            if( basename(boxfiles(ibox)).eq.box_from_mic )then
                boxfile = boxfiles(ibox)
                call box_from_mic%kill
                return
            endif
        end do
    end function boxfile_from_mic_impl

    ! ====================================================================
    ! EXTRACT (SHARED-MEMORY / WORKER)
    ! ====================================================================

    subroutine inmem_initialize(self, params, cline)
        class(extract_inmem_strategy), intent(inout) :: self
        type(parameters),              intent(inout) :: params
        class(cmdline),                intent(inout) :: cline
        call cline%set('mkdir', 'no') ! keep worker behavior (avoid nested dirs)
        call params%new(cline)
    end subroutine inmem_initialize

    subroutine inmem_execute(self, params, cline)
        class(extract_inmem_strategy), intent(inout) :: self
        type(parameters),              intent(inout) :: params
        class(cmdline),                intent(inout) :: cline
        real,    allocatable :: boxdata(:,:)
        logical, allocatable :: mics_mask(:)
        type(mic_extraction)    :: extraction
        type(sp_project)        :: spproj_in, spproj
        type(nrtxtfile)         :: boxfile
        type(oris)              :: os_mic
        type(ori)               :: o_mic, o_tmp
        type(string)            :: output_dir, mic_name, imgkind, boxfile_name, box_fname
        real                    :: prog
        integer                 :: ldim(3), lfoo(3), fromto(2)
        integer                 :: nframes, imic, iptcl, nptcls, nmics, nmics_here, cnt, nmics_tot, ifoo, state
        logical                 :: prog_write
        integer(timer_int_kind) :: t_mic
        character(len=:), allocatable :: fault
        ! init
        output_dir = PATH_HERE
        fromto(:)  = [params%fromp, params%top]
        nmics_here = fromto(2)-fromto(1)+1
        prog_write = .false.
        if( params%stream.eq.'yes' )then
            output_dir = DIR_EXTRACT
            if( cline%defined('dir') ) output_dir = params%dir//'/'
            call spproj%read(params%projfile)
            ! The stream job project is the native sampling authority.
            params%smpd = spproj%get_smpd()
            nmics_tot = spproj%os_mic%get_noris()
            fromto(:)  = [1,1]
            nmics_here = 1
            if( cline%defined('fromp') .and. cline%defined('top') )then
                fromto(:)  = [params%fromp, params%top]
                nmics_here = params%top-params%fromp+1
            endif
            if( nmics_tot /= nmics_here ) THROW_HARD('Incompatible # of integrated micrograph to process!')
        else
            call spproj_in%read_segment(params%oritype, params%projfile)
            nmics_tot = spproj_in%os_mic%get_noris()
            if( spproj_in%get_nintgs() == 0 ) THROW_HARD('No integrated micrograph to process!')
            call spproj%read_non_data_segments(params%projfile)
            call spproj%projinfo%set(1,'projname', get_fbody(params%outfile,METADATA_EXT,separator=.false.))
            call spproj%projinfo%set(1,'projfile', params%outfile)
            call spproj%projinfo%delete_entry('sigma2_state') ! it belongs to the earlier stacks
            params%projfile = params%outfile
            call spproj%os_mic%new(nmics_here, is_ptcl=.false.)
            cnt = 0
            do imic = fromto(1),fromto(2)
                cnt = cnt + 1
                call spproj_in%os_mic%get_ori(imic, o_tmp)
                call spproj%os_mic%set_ori(cnt, o_tmp)
            enddo
            prog_write = .true.
            call spproj_in%kill
        endif
        ! input boxes
        if( cline%defined('dir_box') )then
            if( .not.file_exists(params%dir_box) )then
                write(logfhandle,*)'Directory does not exist: ', params%dir_box%to_char(), 'simple_commanders_pick::exec_extract'
                THROW_HARD('box directory does not exist; exec_extract')
            endif
        endif
        ! sanity checks
        allocate(mics_mask(1:nmics_here), source=.false.)
        nmics  = 0
        nptcls = 0
        do imic = 1,nmics_here
            call spproj%os_mic%get_ori(imic, o_mic)
            state = 1
            if( o_mic%isthere('state') ) state = o_mic%get_state()
            if( state == 0 ) cycle
            if( .not. o_mic%isthere('imgkind') )cycle
            if( .not. o_mic%isthere('intg')    )cycle
            call o_mic%getter('imgkind', imgkind)
            if( imgkind.ne.'mic') cycle
            call o_mic%getter('intg', mic_name)
            if( .not.file_exists(mic_name) )cycle
            ! box input
            if( cline%defined('dir_box') )then
                box_fname = params%dir_box//'/'//fname_new_ext(basename(mic_name),'box')
                if( .not.file_exists(box_fname) )cycle
                boxfile_name = simple_abspath(box_fname, check_exists=.false.)
                call spproj%set_boxfile(imic, boxfile_name)
            else
                boxfile_name = o_mic%get_str('boxfile')
                if( .not.file_exists(boxfile_name) )cycle
            endif
            call find_ldim_nptcls(mic_name, lfoo, nframes )
            if( nframes > 1 ) THROW_HARD('multi-frame extraction not supported; exec_extract')
            mics_mask(imic) = .true.
            nmics = nmics + 1
            if( nmics == 1 )call find_ldim_nptcls(mic_name, ldim, ifoo)
            fault = mic_geometry_fault(lfoo, ldim)
            if( len(fault) > 0 ) THROW_HARD(fault//': '//mic_name%to_char()//'; exec_extract')
            if( nptcls == 0 .and. .not.cline%defined('box') )then
                if( nlines(boxfile_name) > 0 )then
                    call boxfile%new(boxfile_name, 1)
                    nptcls = boxfile%get_ndatalines()
                endif
                if( nptcls == 0 )then
                    call spproj%os_mic%set(imic, 'nptcls', 0)
                    cycle
                endif
                allocate( boxdata(boxfile%get_nrecs_per_line(),nptcls) )
                call boxfile%readNextDataLine(boxdata(:,1))
                call boxfile%kill
                params%box = nint(boxdata(3,1))
            endif
        enddo
        ! actual extraction
        if( nmics == 0 )then
            ! done
        else
            fault = extract_box_fault(params%box)
            if( len(fault) > 0 ) THROW_HARD(fault//'; exec_extract')
            call extraction%new(params, output_dir, ldim, cline%defined('box'))
            prog = 0.0
            do imic = 1,nmics_here
                if( .not.mics_mask(imic) )then
                    call spproj%os_mic%set(imic, 'nptcls', 0)
                    call spproj%os_mic%set_state(imic,     0)
                    cycle
                endif
                t_mic = tic()
                call spproj%os_mic%get_ori(imic, o_mic)
                boxfile_name = o_mic%get_str('boxfile')
                nptcls = 0
                if( nlines(boxfile_name) > 0 )then
                    call boxfile%new(boxfile_name, 1)
                    nptcls = boxfile%get_ndatalines()
                endif
                if( nptcls == 0 ) cycle
                call progress(imic,nmics_tot)
                if(allocated(boxdata))deallocate(boxdata)
                allocate( boxdata(boxfile%get_nrecs_per_line(),nptcls))
                do iptcl=1,nptcls
                    call boxfile%readNextDataLine(boxdata(:,iptcl))
                end do
                call boxfile%kill
                call extraction%extract(params, spproj, imic, boxdata, t_mic, mics_mask(imic))
                if( .not. mics_mask(imic) ) cycle
                if(prog_write) then
                    if( (real(imic) / real(nmics_here)) > prog + 0.05 ) then
                        prog = real(imic) / real(nmics_here)
                        write(logfhandle,'(f4.0,1x,a)') 100.*prog, 'percent of the micrographs processed'
                    endif
                endif
            enddo
        endif
        if( trim(params%stream).eq.'yes' ) call keep_extracted_mics(spproj, mics_mask)
        call spproj%write(params%projfile)
        ! cleanup resources (kept here; finalize_run only reports job finished)
        call extraction%kill
        call o_mic%kill
        call o_tmp%kill
        call os_mic%kill
        call spproj%kill
    end subroutine inmem_execute

    ! the stream's job project keeps the micrographs extracted from, and no stack or particle when there is none
    subroutine keep_extracted_mics( spproj, mics_mask )
        type(sp_project), intent(inout) :: spproj
        logical,          intent(in)    :: mics_mask(:)
        type(oris) :: os_mic
        integer    :: nmics, cnt, imic
        nmics = count(mics_mask)
        if( nmics == 0 )then
            call spproj%os_mic%kill
            call spproj%os_stk%kill
            call spproj%os_ptcl2D%kill
            call spproj%os_ptcl3D%kill
        else
            if( nmics < size(mics_mask) )then
                call os_mic%new(nmics, is_ptcl=.false.)
                cnt = 0
                do imic = 1, size(mics_mask)
                    if( mics_mask(imic) )then
                        cnt = cnt+1
                        call os_mic%transfer_ori(cnt, spproj%os_mic, imic)
                    endif
                enddo
                spproj%os_mic = os_mic
            endif
        endif
        call os_mic%kill
    end subroutine keep_extracted_mics

    ! Why extraction cannot run at this box, '' when it can: a box is even and at least MIN_EXTRACT_BOX; zero says
    ! that none was given and none was picked
    pure function extract_box_fault( box ) result( fault )
        integer, intent(in) :: box
        character(len=:), allocatable :: fault
        character(len=12) :: cbox, cmin
        write(cbox,'(I0)') box
        write(cmin,'(I0)') MIN_EXTRACT_BOX
        fault = ''
        if( box == 0 )then
            fault = 'box cannot be zero'
        else if( box < MIN_EXTRACT_BOX )then
            fault = 'a box of '//trim(cbox)//' is under the smallest box, '//trim(cmin)
        else if( mod(box,2) /= 0 )then
            fault = 'an odd box ('//trim(cbox)//') is not supported, working grids are even: give an even box'
        endif
    end function extract_box_fault

    ! Why a micrograph cannot be extracted with its job's first, '' when it can: the extraction keeps the first one's
    ! size, and the pick-and-extract job picks every micrograph at the first one's sampling
    pure function mic_geometry_fault( ldim, ldim_job, smpd, smpd_job ) result( fault )
        integer,        intent(in) :: ldim(3), ldim_job(3)
        real, optional, intent(in) :: smpd, smpd_job
        character(len=:), allocatable :: fault
        fault = ''
        if( any(ldim(1:2) /= ldim_job(1:2)) )then
            fault = 'micrographs of different sizes in one job'
        else if( present(smpd) .and. present(smpd_job) )then
            if( abs(smpd - smpd_job) > SMPD_REL_TOL * smpd_job ) fault = 'micrographs of different samplings in one job'
        endif
    end function mic_geometry_fault

    ! a run of extraction at params%box into output_dir from micrographs of size ldim; l_box_given: the box given on
    ! the command line, not taken from the box files
    subroutine new_mic_extraction( self, params, output_dir, ldim, l_box_given )
        class(mic_extraction), intent(inout) :: self
        type(parameters),      intent(in)    :: params
        class(string),         intent(in)    :: output_dir
        integer,               intent(in)    :: ldim(3)
        logical,               intent(in)    :: l_box_given
        call self%kill
        self%output_dir  = output_dir
        self%ldim        = ldim
        self%l_box_given = l_box_given
        call self%micrograph%new([ldim(1),ldim(2),1], params%smpd)
        if( trim(params%extractfrommov).ne.'yes' ) call self%extractor%init_mic(params%box, (params%pcontrast .eq. 'black'))
        ! The box and the sampling of the particles that are written: the box given on the micrograph's grid
        ! and the project's sampling, or what the extractor delivers at the movie's native sampling
        self%l_native    = trim(params%mov_sampling).eq.'native'
        self%l_stk_known = .not. self%l_native
        self%stk_box     = params%box
        self%stk_smpd    = params%smpd
        self%iptcl_glob  = 0
    end subroutine new_mic_extraction

    ! micrograph imic of spproj with its boxes (boxdata: x, y, box, box, ... a column a particle, the corners on the
    ! micrograph's grid): the windows inside the micrograph cut from its file, normalised and written as its stack, its
    ! particle count set and its particles' rows added; l_extracted .false. when no window lies inside. t_mic: the
    ! clock at the start of the micrograph's record
    subroutine extract_mic( self, params, spproj, imic, boxdata, t_mic, l_extracted )
        use simple_ctf_estimate_fit, only: ctf_estimate_fit
        class(mic_extraction),   intent(inout) :: self
        type(parameters),        intent(inout) :: params
        type(sp_project),        intent(inout) :: spproj
        integer,                 intent(in)    :: imic
        real,                    intent(inout) :: boxdata(:,:)
        integer(timer_int_kind), intent(in)    :: t_mic
        logical,                 intent(out)   :: l_extracted
        integer, allocatable :: ptcl_inds(:)
        logical, allocatable :: oris_mask(:)
        type(ori)               :: o_mic
        type(ctfparams)         :: ctfparms
        type(ctf_estimate_fit)  :: ctffit
        type(stack_io)          :: stkio_w
        type(string)            :: mic_name, stack, ctfdoc, ext
        real                    :: ptcl_pos(2), stk_mean, stk_sdev, stk_max, stk_min, dfx, dfy
        integer                 :: nptcls, nptcls2extract, iptcl, iptcl_g, box, cnt, i
        logical                 :: l_ctfpatch, l_gid_present, l_ogid_present
        integer(timer_int_kind) :: t
        real(dp)                :: rt_boxes, rt_buffers, rt_read, rt_windows, rt_write, rt_rows
        l_extracted = .false.
        call spproj%os_mic%get_ori(imic, o_mic)
        nptcls = size(boxdata,2)
        allocate(oris_mask(nptcls), source=.false.)
        do iptcl=1,nptcls
            box = nint(boxdata(3,iptcl))
            if( nint(boxdata(3,iptcl)) /= nint(boxdata(4,iptcl)) )then
                THROW_HARD('only square windows allowed; exec_extract')
            endif
            if( box /= params%box ) boxdata(1:2,iptcl) = boxdata(1:2,iptcl) - real(params%box-box)/2.
            if( .not. self%l_box_given .and. nint(boxdata(3,iptcl)) /= params%box )then
                write(logfhandle,*) 'box_current: ', nint(boxdata(3,iptcl)), 'box in params: ', params%box
                THROW_HARD('inconsistent box sizes in box files; exec_extract')
            endif
            oris_mask(iptcl) = (trim(params%outside).eq.'yes') .or. window_inside(self%ldim, nint(boxdata(1:2,iptcl)), params%box)
        end do
        nptcls2extract = count(oris_mask)
        call spproj%os_mic%set(imic, 'nptcls', nptcls2extract)
        if( nptcls2extract == 0 ) return
        allocate(ptcl_inds(nptcls2extract), source=0)
        cnt = 0
        do iptcl=1,nptcls
            if( oris_mask(iptcl) )then
                cnt = cnt + 1
                ptcl_inds(cnt) = iptcl
            endif
        enddo
        ctfparms      = o_mic%get_ctfvars()
        ctfparms%smpd = params%smpd
        if( o_mic%isthere('dfx') )then
            if( .not.o_mic%isthere('cs') .or. .not.o_mic%isthere('kv') .or. .not.o_mic%isthere('fraca') )then
                THROW_HARD('input lacks at least cs, kv or fraca; exec_extract')
            endif
        endif
        call o_mic%getter('intg', mic_name)
        ext   = fname2ext(basename(mic_name))
        stack = self%output_dir//EXTRACT_STK_FBODY//get_fbody(basename(mic_name), ext)//STK_EXT
        if( L_BENCH_GLOB )then
            rt_boxes = toc(t_mic)
            t = tic()
        endif
        if( .not. self%l_native ) call prepimgbatch(nptcls2extract)
        if( L_BENCH_GLOB )then
            rt_buffers = toc(t)
            rt_read    = 0._dp
            t = tic()
        endif
        if( trim(params%extractfrommov).eq.'yes' )then
            if( trim(params%ctf).eq.'flip' .and. o_mic%isthere('dfx') )then
                THROW_HARD('extractfrommov=yes does not support ctf=flip')
            endif
            call self%extractor%init_mov(o_mic, params)
            if( self%l_native )then
                if( .not. self%extractor%from_mov() ) THROW_HARD('mov_sampling=native needs the motion model of every micrograph; exec_extract')
                if( self%l_stk_known )then
                    if( self%extractor%get_box() /= self%stk_box .or. abs(self%extractor%get_smpd() - self%stk_smpd) > 1.e-6*self%stk_smpd )then
                        THROW_HARD('mov_sampling=native needs movies of one native sampling and scale; exec_extract')
                    endif
                endif
                self%stk_box     = self%extractor%get_box()
                self%stk_smpd    = self%extractor%get_smpd()
                self%l_stk_known = .true.
                call prepimgbatch(nptcls2extract)
            endif
        endif
        if( self%extractor%from_mov() )then
            call self%extractor%extract_particles(ptcl_inds, nint(boxdata), self%imgs, stk_min,stk_max,stk_mean,stk_sdev)
        else
            call self%micrograph%read(mic_name, 1)
            if( trim(params%backgr_subtr).eq.'yes') call self%micrograph%subtract_background(HP_BACKGR_SUBTR)
            if( L_BENCH_GLOB )then
                rt_read = toc(t)
                t = tic()
            endif
            call self%extractor%extract_particles_from_mic(self%micrograph, ptcl_inds, nint(boxdata), self%imgs,&
                &stk_min,stk_max,stk_mean,stk_sdev)
        endif
        if( L_BENCH_GLOB )then
            rt_windows = toc(t)
            t = tic()
        endif
        ctfparms%smpd = self%stk_smpd
        call stkio_w%open(stack, self%stk_smpd, 'write', box=self%stk_box, wfloat16=trim(params%wfloat16).eq.'yes')
        do i = 1,nptcls2extract
            call stkio_w%write(i, self%imgs(i))
        enddo
        call stkio_w%close
        call self%imgs(1)%update_header_stats(stack, [stk_min, stk_max, stk_mean, stk_sdev])
        if( L_BENCH_GLOB )then
            rt_write = toc(t)
            t = tic()
        endif
        call spproj%add_stk(stack, ctfparms)
        l_ctfpatch = .false.
        if( o_mic%isthere('ctfdoc') )then
            ctfdoc = o_mic%get_str('ctfdoc')
            if( file_exists(ctfdoc) )then
                call ctffit%read_doc(ctfdoc)
                l_ctfpatch = .true.
            endif
        endif
        l_ogid_present = o_mic%isthere('ogid')
        l_gid_present  = o_mic%isthere('gid')
        !$omp parallel do schedule(static) default(shared) proc_bind(close)&
        !$omp private(i,iptcl,iptcl_g,ptcl_pos,dfx,dfy)
        do i = 1,nptcls2extract
            iptcl    = ptcl_inds(i)
            iptcl_g  = self%iptcl_glob + i
            ptcl_pos = boxdata(1:2,iptcl)
            ! index in physical stack
            call spproj%os_ptcl2D%set(iptcl_g, 'indstk', i)
            call spproj%os_ptcl3D%set(iptcl_g, 'indstk', i)
            ! picking position: on the micrograph's grid, the corner that with half the written box gives the centre
            call spproj%set_boxcoords(iptcl_g, nint(ptcl_pos) + (params%box - self%stk_box)/2)
            ! CTF parameters
            if( l_ctfpatch )then
                ptcl_pos = ptcl_pos+1.+real(params%box/2)
                call ctffit%pix2polyvals(ptcl_pos(1),ptcl_pos(2), dfx,dfy)
                call spproj%os_ptcl2D%set_dfx(iptcl_g,dfx)
                call spproj%os_ptcl2D%set_dfy(iptcl_g,dfy)
                call spproj%os_ptcl3D%set_dfx(iptcl_g,dfx)
                call spproj%os_ptcl3D%set_dfy(iptcl_g,dfy)
            endif
            ! optical group
            if( l_ogid_present )then
                call spproj%os_ptcl2D%set(iptcl_g,'ogid',o_mic%get('ogid'))
                call spproj%os_ptcl3D%set(iptcl_g,'ogid',o_mic%get('ogid'))
            endif
            if( l_gid_present )then
                call spproj%os_ptcl2D%set(iptcl_g,'gid',o_mic%get('gid'))
                call spproj%os_ptcl3D%set(iptcl_g,'gid',o_mic%get('gid'))
            endif
        end do
        !$omp end parallel do
        self%iptcl_glob = self%iptcl_glob + nptcls2extract
        call ctffit%kill
        if( L_BENCH_GLOB )then
            rt_rows = toc(t)
            call write_bench
        endif
        call o_mic%kill
        l_extracted = .true.

    contains

        subroutine write_bench
            use simple_bench_io, only: open_bench_report, write_process_bench_context, write_bench_total, write_bench_team
            character(len=*), parameter :: PREFIX = 'extract'
            type(string) :: fname
            real(dp)     :: rt_tot, ts(2)
            integer      :: fnr
            rt_tot = toc(t_mic)
            fname  = basename(mic_name)
            call open_bench_report(fnr, 'EXTRACT', part=params%part, numlen=params%numlen)
            write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
            write(fnr,'(a,a)')       PREFIX//' micrograph                  : ', fname%to_char()
            write(fnr,'(a,i0,a,i0)') PREFIX//' micrograph size             : ', self%ldim(1), ' x ', self%ldim(2)
            write(fnr,'(a,i0)')      PREFIX//' box                         : ', self%stk_box
            write(fnr,'(a,i0)')      PREFIX//' particles                   : ', nptcls2extract
            write(fnr,'(a,l1)')      PREFIX//' from movie                  : ', self%extractor%from_mov()
            call write_process_bench_context(fnr, PREFIX, params%pid, nthr_glob)
            write(fnr,'(a)') ''
            write(fnr,'(a)') '*** TIMINGS (s) ***'
            write(fnr,'(a,1x,f0.3)') PREFIX//' box file                    :', rt_boxes
            write(fnr,'(a,1x,f0.3)') PREFIX//' particle buffers            :', rt_buffers
            write(fnr,'(a,1x,f0.3)') PREFIX//' reading and background      :', rt_read
            write(fnr,'(a,1x,f0.3)') PREFIX//' windows and normalisation   :', rt_windows
            write(fnr,'(a,1x,f0.3)') PREFIX//' stack writing               :', rt_write
            write(fnr,'(a,1x,f0.3)') PREFIX//' project rows                :', rt_rows
            call write_bench_total(fnr, PREFIX, rt_boxes + rt_buffers + rt_read + rt_windows + rt_write + rt_rows, rt_tot)
            if( .not. self%extractor%from_mov() )then
                ts = self%extractor%get_mic_seconds()
                write(fnr,'(a)') ''
                write(fnr,'(a)') '*** THREAD-SECONDS (summed over threads; not wall time) ***'
                call write_bench_team(fnr, PREFIX//' windows and normalisation', sum(ts), rt_windows, nthr_glob)
                write(fnr,'(a,1x,f0.3)') PREFIX//' windows                     :', ts(1)
                write(fnr,'(a,1x,f0.3)') PREFIX//' normalisation               :', ts(2)
            endif
            call fclose(fnr)
        end subroutine write_bench

        subroutine prepimgbatch( batchsz )
            integer, intent(in) :: batchsz
            integer :: i
            logical :: doprep
            doprep = .false.
            if( .not. allocated(self%imgs) )then
                doprep = .true.
            else
                if( batchsz > size(self%imgs) ) doprep = .true.
                if( doprep ) call dealloc_imgarr(self%imgs)
            endif
            if( doprep )then
                allocate(self%imgs(batchsz))
                !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
                do i = 1,batchsz
                    call self%imgs(i)%new([self%stk_box, self%stk_box, 1], self%stk_smpd, wthreads=.false.)
                end do
                !$omp end parallel do
            endif
        end subroutine prepimgbatch

    end subroutine extract_mic

    subroutine kill_mic_extraction( self )
        class(mic_extraction), intent(inout) :: self
        if( allocated(self%imgs) ) call dealloc_imgarr(self%imgs)
        call self%extractor%kill
        call self%micrograph%kill
        call self%output_dir%kill
        self%ldim        = 0
        self%stk_box     = 0
        self%iptcl_glob  = 0
        self%stk_smpd    = 0.
        self%l_box_given = .false.
        self%l_native    = .false.
        self%l_stk_known = .false.
    end subroutine kill_mic_extraction

    ! The stream's pick-and-extract job on its own project (pick_extract_set), its parameters made from cline
    subroutine run_pick_extract( cline )
        use simple_gui_communicator, only: gui_communicator
        class(cmdline), intent(inout) :: cline
        type(parameters)       :: params
        type(gui_communicator) :: gui_comm
        call params%new(cline)
        call pick_extract_exec(params, cline)
        if( trim(params%extract).eq.'yes' )then
            call gui_comm%new(params)
            call gui_comm%add_metadata(params%projfile, oritype='ptcl')
            call gui_comm%kill()
        endif
        call qsys_declare_part_finished(params, string('simple_commanders_pick :: exec_pick_extract'))
        call simple_end('**** SIMPLE_PICK_EXTRACT NORMAL STOP ****')
    end subroutine run_pick_extract

    ! The micrographs fromp..top of the job's project picked, each from its file, and their picks held; then, with
    ! extract=yes, each micrograph's windows cut at its picks; the project updated in place and written once
    subroutine pick_extract_exec( params, cline )
        use simple_picker_iter, only: picker_iter
        type(parameters), intent(inout) :: params
        class(cmdline),   intent(inout) :: cline
        type(mic_picks), allocatable :: picks(:)
        real,            allocatable :: boxdata(:,:)
        logical,         allocatable :: mics_mask(:)
        type(picker_iter)       :: piter
        type(mic_extraction)    :: extraction
        type(sp_project)        :: spproj
        type(oris)              :: os_mic
        type(ori)               :: o_mic
        type(string)            :: micname, output_dir_picker, output_dir_extract, boxfile, thumb_den, imgkind
        integer                 :: fromto(2), imic, ntot, state, nvalid, i, nptcls, ldim(3), ldim_job(3), nframes, box_given
        real                    :: smpd_mic
        logical                 :: l_extract, l_made, l_box_given
        integer(timer_int_kind) :: t_mic
        character(len=:), allocatable :: fault
        l_extract = trim(params%extract).eq.'yes'
        ! extraction's box: box_extract, then box, then the first picks'; a given one is checked before any work
        l_box_given = l_extract .and. (cline%defined('box_extract') .or. cline%defined('box'))
        if( l_box_given )then
            box_given = params%box
            if( cline%defined('box_extract') ) box_given = params%box_extract
            fault = extract_box_fault(box_given)
            if( len(fault) > 0 ) THROW_HARD(fault//'; exec_pick_extract')
        endif
        call spproj%read(params%projfile)
        if( spproj%get_nintgs() == 0 ) THROW_HARD('no micrograph to process!')
        params%smpd = spproj%os_mic%get(1,'smpd')
        call cline%set('smpd',params%smpd)
        ! output directories
        output_dir_picker = DIR_PICKER
        if( l_extract ) output_dir_extract = DIR_EXTRACT
        if( cline%defined('dir') )then
            output_dir_picker = filepath(params%dir,output_dir_picker)//'/'
            if( l_extract ) output_dir_extract = filepath(params%dir,output_dir_extract)//'/'
        endif
        call simple_mkdir(output_dir_picker)
        if( l_extract ) call simple_mkdir(output_dir_extract)
        ! picker specs
        select case(trim(params%picker))
            case('new')
                if( .not. cline%defined('pickrefs') .and. .not. cline%defined('moldiam') )then
                    THROW_HARD('MOLDIAM required for picker=new')
                endif
            case('segdiam')
                if( .not.cline%defined('moldiam_max') )then
                    THROW_WARN('MOLDIAM_MAX not set on command line, falling back on default value: '//int2str(int(params%moldiam_max))//' A')
                endif
            case DEFAULT
                THROW_HARD('Unsupported PICKER: '//trim(params%picker))
        end select
        ! range
        fromto(:) = 1
        if( cline%defined('fromp') .and. cline%defined('top') )then
            fromto(:) = [params%fromp, params%top]
        endif
        ntot   = fromto(2) - fromto(1) + 1
        if( l_extract )then
            if( spproj%os_mic%get_noris() /= ntot ) THROW_HARD('Incompatible # of integrated micrograph to process!')
        endif
        ! the picks
        nvalid = 0
        allocate(picks(fromto(1):fromto(2)))
        do imic = fromto(1),fromto(2)
            call spproj%os_mic%get_ori(imic, o_mic)
            state = 1
            if( o_mic%isthere('state') ) state = o_mic%get_state()
            if( state == 0 ) cycle
            if( .not.o_mic%isthere('intg')   )cycle
            call o_mic%getter('intg', micname)
            if( .not.file_exists(micname)) cycle
            ! one job, one size and one sampling: the first micrograph's
            call find_ldim_nptcls(micname, ldim, nframes)
            if( nvalid == 0 ) ldim_job = ldim
            smpd_mic = params%smpd
            if( o_mic%isthere('smpd') ) smpd_mic = o_mic%get('smpd')
            fault = mic_geometry_fault(ldim, ldim_job, smpd_mic, params%smpd)
            if( len(fault) > 0 ) THROW_HARD(fault//': '//micname%to_char()//'; exec_pick_extract')
            params%lp = max(params%fny, params%lp_pick)
            call piter%iterate(params, cline, params%smpd, micname, output_dir_picker, boxfile, thumb_den, nptcls,&
                &boxes=picks(imic)%boxes)
            call o_mic%set('nptcls', nptcls)
            if( nptcls > 0 )then
                call o_mic%set('boxfile', boxfile)
                call o_mic%set('thumb_den', thumb_den)
            else
                call o_mic%set_state(0)
            endif
            call spproj%os_mic%set_ori(imic, o_mic)
            nvalid = nvalid+1
        enddo
        if( l_extract )then
            ! the windows at the picks held
            if( cline%defined('box_extract') ) params%box = params%box_extract
            allocate(mics_mask(fromto(1):fromto(2)), source=.false.)
            l_made = .false.
            do imic = fromto(1),fromto(2)
                if( .not. allocated(picks(imic)%boxes) ) cycle
                if( size(picks(imic)%boxes, 2) == 0 ) cycle
                call spproj%os_mic%get_ori(imic, o_mic)
                if( .not. o_mic%isthere('imgkind') ) cycle
                call o_mic%getter('imgkind', imgkind)
                if( imgkind.ne.'mic' ) cycle
                call o_mic%getter('intg', micname)
                call find_ldim_nptcls(micname, ldim, nframes)
                if( nframes > 1 ) THROW_HARD('multi-frame extraction not supported; exec_pick_extract')
                if( .not. l_made )then
                    if( .not. l_box_given )then
                        if( params%box == 0 ) params%box = picks(imic)%boxes(3,1)
                        fault = extract_box_fault(params%box)
                        if( len(fault) > 0 ) THROW_HARD(fault//'; exec_pick_extract')
                    endif
                    call extraction%new(params, output_dir_extract, ldim, l_box_given)
                    l_made = .true.
                endif
                t_mic = tic()
                call progress(imic, ntot)
                boxdata = real(picks(imic)%boxes)
                call extraction%extract(params, spproj, imic, boxdata, t_mic, mics_mask(imic))
            enddo
            call keep_extracted_mics(spproj, mics_mask)
            call spproj%write(params%projfile)
        else
            if( ntot > 1 )then
                ! purging state=0 and nptcls=0 mics such that all mics (nmics>1)
                ! can be assumed valid
                call os_mic%new(nvalid, is_ptcl=.false.)
                i = 0
                do imic = fromto(1),fromto(2)
                    state  = spproj%os_mic%get_state(imic)
                    nptcls = spproj%os_mic%get_int(imic,'nptcls')
                    if( (state == 1) .and. (nptcls > 0) )then
                        i = i+1
                        call os_mic%transfer_ori(i, spproj%os_mic, imic)
                    endif
                enddo
                spproj%os_mic = os_mic
                call os_mic%kill
            endif
            call spproj%write_segment_inside(params%oritype, params%projfile)
        endif
        call extraction%kill
        call o_mic%kill
        call piter%kill
        call spproj%kill
    end subroutine pick_extract_exec

    subroutine inmem_finalize_run(self, params, cline)
        class(extract_inmem_strategy), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        class(cmdline),                intent(inout) :: cline
        call qsys_declare_part_finished(params, string('simple_commanders_pick :: exec_extract'))
    end subroutine inmem_finalize_run

    subroutine inmem_cleanup(self, params, cline)
        class(extract_inmem_strategy), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        class(cmdline),                intent(inout) :: cline
        ! No-op
    end subroutine inmem_cleanup

    function inmem_end_message(self) result(msg)
        class(extract_inmem_strategy), intent(in) :: self
        character(len=:), allocatable :: msg
        msg = '**** SIMPLE_EXTRACT NORMAL STOP ****'
    end function inmem_end_message

    ! ====================================================================
    ! DISTRIBUTED EXTRACT (MASTER)
    ! ====================================================================

    subroutine distr_initialize(self, params, cline)
        class(extract_distr_strategy), intent(inout) :: self
        type(parameters),              intent(inout) :: params
        class(cmdline),                intent(inout) :: cline
        type(ori)    :: o_mic
        type(string) :: mic_name, imgkind, boxfile_name
        integer      :: lfoo(3)
        integer      :: nframes, imic, nmics_tot, nmics, state
        type(string) :: boxfile_from_dir
        call params%new(cline)
        ! mirror master behavior: avoid nested directory structure in workers
        call cline%set('mkdir', 'no')
        call self%spproj%read(params%projfile)
        if( self%spproj%get_nintgs() == 0 ) THROW_HARD('No integrated micrograph to process!')
        nmics_tot = self%spproj%os_mic%get_noris()
        self%nmics_tot = nmics_tot
        if( nmics_tot < params%nparts ) params%nparts = nmics_tot
        ! wipe previous stacks & particles
        call self%spproj%os_stk%kill
        call self%spproj%os_ptcl2D%kill
        call self%spproj%os_ptcl3D%kill
        call self%spproj%os_cls2D%kill
        call self%spproj%os_cls3D%kill
        call self%spproj%os_out%kill
        call self%spproj%projinfo%delete_entry('sigma2_state') ! it belongs to those stacks
        ! input directory for boxfiles (optional)
        if( cline%defined('dir_box') )then
            if( trim(params%mkdir).eq.'yes' .and. params%dir_box%to_char([1,1]).ne.'/')then
                params%dir_box = filepath(PATH_PARENT,params%dir_box)
            endif
            params%dir_box = simple_abspath(params%dir_box)
            if( file_exists(params%dir_box) )then
                call simple_list_files_regexp(params%dir_box,'\.box$', self%boxfiles)
                if(.not.allocated(self%boxfiles))then
                    write(logfhandle,*)'No box file found in ', params%dir_box%to_char(), '; exec_extract_distr'
                    THROW_HARD('No box file found; exec_extract_distr, 1')
                endif
                if(size(self%boxfiles)==0)then
                    write(logfhandle,*)'No box file found in ', params%dir_box%to_char(), '; exec_extract_distr'
                    THROW_HARD('No box file found; exec_extract_distr 2')
                endif
            else
                write(logfhandle,*)'Directory does not exist: ', params%dir_box%to_char(), 'exec_extract_distr'
                THROW_HARD('box directory does not exist; exec_extract_distr')
            endif
            call cline%set('dir_box', params%dir_box)
        endif
        call self%spproj%write(params%projfile)
        ! sanity checks (count eligible micrographs)
        nmics  = 0
        do imic = 1, nmics_tot
            call self%spproj%os_mic%get_ori(imic, o_mic)
            state = 1
            if( o_mic%isthere('state') ) state = o_mic%get_state()
            if( state == 0 ) cycle
            if( .not. o_mic%isthere('imgkind') )cycle
            if( .not. o_mic%isthere('intg')    )cycle
            call o_mic%getter('imgkind', imgkind)
            if( imgkind.ne.'mic') cycle
            call o_mic%getter('intg', mic_name)
            if( .not.file_exists(mic_name) )cycle
            ! box input
            if( cline%defined('dir_box') )then
                boxfile_from_dir = boxfile_from_mic_impl(mic_name, self%boxfiles)
                if( boxfile_from_dir.eq.NIL )cycle
            else
                call o_mic%getter('boxfile', boxfile_name)
                if( .not.file_exists(boxfile_name) )cycle
            endif
            call find_ldim_nptcls(mic_name, lfoo, nframes )
            if( nframes > 1 ) THROW_HARD('multi-frame extraction not supported; exec_extract_distr')
            nmics = nmics + 1
        enddo
        if( nmics == 0 ) THROW_HARD('No particles to extract! exec_extract_distr')
        call o_mic%kill
        ! setup distributed environment + job description
        call self%qenv%new(params, params%nparts)
        call cline%gen_job_descr(self%job_descr)
    end subroutine distr_initialize

    subroutine distr_execute(self, params, cline)
        class(extract_distr_strategy), intent(inout) :: self
        type(parameters),              intent(inout) :: params
        class(cmdline),                intent(inout) :: cline
        type(string), allocatable :: stktab(:), parts_fname(:)
        type(sp_project) :: spproj_part
        type(ori)        :: o_mic, o_tmp
        type(oris)       :: os_stk
        integer          :: boxcoords(2)
        type(string)     :: partsfile
        real             :: dfx, dfy, angast, phshift, ogid, gid
        integer          :: imic, i, nmics_tot, cnt, istk, nstks, ipart, numlen
        ! schedule jobs
        call self%qenv%gen_scripts_and_schedule_jobs( self%job_descr, algnfbody=string(ALGN_FBODY), &
            &extra_params=params)
        ! ASSEMBLY
        allocate(parts_fname(params%nparts))
        numlen = len(int2str(params%nparts))
        do ipart = 1, params%nparts
            parts_fname(ipart) = ALGN_FBODY//int2str_pad(ipart,numlen)//METADATA_EXT
        enddo
        nmics_tot = self%nmics_tot
        ! copy updated micrographs
        cnt   = 0
        nstks = 0
        do ipart = 1, params%nparts
            partsfile = parts_fname(ipart)
            call spproj_part%read_segment('mic', partsfile)
            do imic = 1, spproj_part%os_mic%get_noris()
                cnt = cnt + 1
                call spproj_part%os_mic%get_ori(imic, o_mic)
                call self%spproj%os_mic%set_ori(cnt, o_mic)
                if( o_mic%isthere('nptcls') )then
                    if( o_mic%get_int('nptcls') > 0 ) nstks = nstks + 1
                endif
            enddo
            call spproj_part%kill
        enddo
        if( cnt /= nmics_tot ) THROW_HARD('Inconstistent number of micrographs in individual projects')
        ! fetch stacks table
        if( nstks > 0 )then
            call os_stk%new(nstks, is_ptcl=.false.)
            allocate(stktab(nstks))
            cnt = 0
            do ipart = 1, params%nparts
                call spproj_part%read_segment('stk', parts_fname(ipart))
                do istk = 1, spproj_part%os_stk%get_noris()
                    cnt = cnt + 1
                    call spproj_part%os_stk%get_ori(istk, o_tmp)
                    call os_stk%set_ori(cnt, o_tmp)
                    stktab(cnt) = os_stk%get_str(cnt,'stk')
                enddo
                call spproj_part%kill
            enddo
            call self%spproj%add_stktab(stktab, os_stk)
            ! transfer particle locations + CTF parameters + group IDs
            cnt = 0
            do ipart = 1, params%nparts
                call spproj_part%read_segment('ptcl2D', parts_fname(ipart))
                do i = 1, spproj_part%os_ptcl2D%get_noris()
                    cnt = cnt + 1
                    call spproj_part%get_boxcoords(i, boxcoords)
                    call self%spproj%set_boxcoords(cnt, boxcoords)
                    if( spproj_part%os_ptcl2D%isthere(i,'dfx') )then
                        dfx = spproj_part%os_ptcl2D%get_dfx(i)
                        dfy = spproj_part%os_ptcl2D%get_dfy(i)
                        call self%spproj%os_ptcl2D%set_dfx(cnt, dfx)
                        call self%spproj%os_ptcl2D%set_dfy(cnt, dfy)
                        call self%spproj%os_ptcl3D%set_dfx(cnt, dfx)
                        call self%spproj%os_ptcl3D%set_dfy(cnt, dfy)
                    endif
                    if( spproj_part%os_ptcl2D%isthere(i,'angast') )then
                        angast = spproj_part%os_ptcl2D%get(i, 'angast')
                        call self%spproj%os_ptcl2D%set(cnt, 'angast', angast)
                        call self%spproj%os_ptcl3D%set(cnt, 'angast', angast)
                    endif
                    if( spproj_part%os_ptcl2D%isthere(i,'phshift') )then
                        phshift = spproj_part%os_ptcl2D%get(i, 'phshift')
                        call self%spproj%os_ptcl2D%set(cnt, 'phshift', phshift)
                        call self%spproj%os_ptcl3D%set(cnt, 'phshift', phshift)
                    endif
                    if( spproj_part%os_ptcl2D%isthere(i,'ogid') )then
                        ogid = spproj_part%os_ptcl2D%get(i, 'ogid')
                        call self%spproj%os_ptcl2D%set(cnt,'ogid',ogid)
                        call self%spproj%os_ptcl3D%set(cnt,'ogid',ogid)
                    endif
                    if( spproj_part%os_ptcl2D%isthere(i,'gid') )then
                        gid = spproj_part%os_ptcl2D%get(i, 'gid')
                        call self%spproj%os_ptcl2D%set(cnt,'gid',gid)
                        call self%spproj%os_ptcl3D%set(cnt,'gid',gid)
                    endif
                enddo
                call spproj_part%kill
            enddo
            call os_stk%kill
            if( allocated(stktab) ) deallocate(stktab)
        endif
        ! final write
        call self%spproj%write(params%projfile)
        ! cleanup locals
        if( allocated(parts_fname) ) deallocate(parts_fname)
        call o_mic%kill
        call o_tmp%kill
    end subroutine distr_execute

    subroutine distr_finalize_run(self, params, cline)
        class(extract_distr_strategy), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        class(cmdline),                intent(inout) :: cline
        ! No-op (master ends via workflow)
    end subroutine distr_finalize_run

    subroutine distr_cleanup(self, params, cline)
        class(extract_distr_strategy), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        class(cmdline),                intent(inout) :: cline
        call self%spproj%kill
        if( allocated(self%boxfiles) ) deallocate(self%boxfiles)
        call qsys_cleanup(params)
        call self%qenv%kill
        call self%job_descr%kill
    end subroutine distr_cleanup

    function distr_end_message(self) result(msg)
        class(extract_distr_strategy), intent(in) :: self
        character(len=:), allocatable :: msg
        msg = '**** SIMPLE_EXTRACT_DISTR NORMAL STOP ****'
    end function distr_end_message

end module simple_extract_strategy
