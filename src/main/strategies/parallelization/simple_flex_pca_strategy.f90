!@descr: flex_pca execution strategies: shared memory, distributed master, distributed worker
!
! The strategy owns the ROLE of a run and everything that follows from it: the qsys context,
! the partition of the particle selection, the rounds and their control state, and the
! worker's stage dispatch. Domain modules (model, em, rec3D) own the numerics; they receive the
! strategy as a `flex_pca_rounds` (simple_flex_pca_rounds) and never query their role
! otherwise. Same lifecycle as rec3D/refine3D: initialize -> execute -> finalize_run ->
! cleanup. The flex_pca commander selects shared memory or the distributed master
! (explicit zero or nparts>1); the worker commander runs the worker strategy. The master and shared-memory
! roles settle the canonical sigma2 state before any part command line exists.
module simple_flex_pca_strategy
use simple_core_module_api,          only: arr2txtfile, chash, del_file, int2str, int2str_pad, &
    &logfhandle, simple_exception, simple_mkdir, simple_rmdir, string, tic, timer_int_kind, toc, TXT_EXT
use, intrinsic :: iso_fortran_env,   only: int64
use simple_defs,                     only: MAXIMGBATCHSZ, nthr_glob, L_BENCH_GLOB
use simple_qsys_resident_lane,       only: resident_job_allocation, resident_job_exchange
use simple_qsys_lanes,               only: qsys_lanes
use simple_node,                     only: node, allowance
use simple_allocation_record,        only: allocation_record
use simple_gpu_open,                 only: parts_mlx_key
use simple_gpu_budget,               only: gpu_share_count
use simple_resource_plan,            only: resource_plan, check_plan_keys, choose_exchange_carrier
use simple_resource_demand,          only: demand
use simple_resource_records,         only: write_resources_plan, write_resources_survey
use simple_builder,                  only: builder
use simple_cmdline,                  only: cmdline
use simple_parameters,               only: parameters
use simple_qsys_env,                 only: qsys_env
use simple_flex_demand,              only: start_flex_records, finish_flex_records, flex_current_bytes, plan_flex, flex_partition_valid, admit_flex
use simple_flex_pca_rounds,          only: flex_pca_rounds, flex_pca_rounds_shmem
use simple_flex_pca_stages,          only: flex_stage_request, FLEX_FIT_ALL, &
    &PCA_STAGE_PROBE, PCA_STAGE_FULLSET, PCA_STAGE_EMBED
use simple_flex_pca_artifacts,       only: flex_pca_local_part_dir
use simple_flex_pca_application,     only: flex_pca_application
use simple_flex_pca_project_gateway, only: ensure_canonical_sigma_state
use simple_master_layout,            only: set_master_threads, ptcl_buffer_budget
use simple_part_exchange,            only: part_exchange, exchange_bytes
use simple_part_layout,              only: part_layout
use simple_shared_memory,            only: shared_memory
implicit none
private
#include "simple_local_flags.inc"

public :: flex_pca_strategy, flex_pca_worker_strategy, create_flex_pca_strategy

! The lifecycle. Every strategy is also a flex_pca_rounds, which is what the domain code sees.
type, abstract :: flex_pca_strategy
  contains
    procedure(init_interface),     deferred :: initialize
    procedure(exec_interface),     deferred :: execute
    procedure(finalize_interface), deferred :: finalize_run
    procedure(cleanup_interface),  deferred :: cleanup
end type flex_pca_strategy

type, extends(flex_pca_strategy) :: flex_pca_shmem_strategy
    type(flex_pca_rounds_shmem) :: rounds
  contains
    procedure :: initialize   => shmem_initialize
    procedure :: execute      => shmem_execute
    procedure :: finalize_run => shmem_finalize_run
    procedure :: cleanup      => shmem_cleanup
end type flex_pca_shmem_strategy

type, extends(flex_pca_strategy) :: flex_pca_worker_strategy
    type(flex_pca_rounds_shmem) :: rounds
    integer(int64)              :: planes_room = 0_int64 ! the bytes this part may hold prepared planes in
  contains
    procedure :: initialize   => worker_initialize
    procedure :: execute      => worker_execute
    procedure :: finalize_run => worker_finalize_run
    procedure :: cleanup      => worker_cleanup
end type flex_pca_worker_strategy

! The distributed master's qsys context: qenv, job_descr, one part_params per part (the
! part's particle list as pindfile=), the master thread budget.
type, extends(flex_pca_rounds) :: flex_pca_master_rounds
    type(qsys_env)                :: qenv
    type(chash)                   :: job_descr
    type(chash),      allocatable :: part_params(:)
    integer                       :: nthr_master = 1 ! the master process's shared-memory budget (set_master_threads)
    character(len=:), allocatable :: part_dir
    type(resource_plan)           :: plan
    type(demand)                  :: worker, master
    type(qsys_lanes), pointer     :: lanes   => null()
    logical                       :: planned = .false.
  contains
    procedure :: plan_partitions => master_plan_partitions
    procedure :: run_stage       => master_run_stage
end type flex_pca_master_rounds

type, extends(flex_pca_strategy) :: flex_pca_master_strategy
    type(flex_pca_master_rounds) :: rounds
  contains
    procedure :: initialize   => master_initialize
    procedure :: execute      => master_execute
    procedure :: finalize_run => master_finalize_run
    procedure :: cleanup      => master_cleanup
end type flex_pca_master_strategy

abstract interface
    subroutine init_interface( self, params, build, cline )
        import :: flex_pca_strategy, parameters, builder, cmdline
        class(flex_pca_strategy), intent(inout) :: self
        type(parameters),         intent(inout) :: params
        type(builder),            intent(inout) :: build
        class(cmdline),           intent(inout) :: cline
    end subroutine init_interface
    subroutine exec_interface( self, params, build, cline )
        import :: flex_pca_strategy, parameters, builder, cmdline
        class(flex_pca_strategy), intent(inout) :: self
        type(parameters),         intent(inout) :: params
        type(builder),            intent(inout) :: build
        class(cmdline),           intent(inout) :: cline
    end subroutine exec_interface
    subroutine finalize_interface( self, params, build, cline )
        import :: flex_pca_strategy, parameters, builder, cmdline
        class(flex_pca_strategy), intent(inout) :: self
        type(parameters),         intent(inout) :: params
        type(builder),            intent(inout) :: build
        class(cmdline),           intent(inout) :: cline
    end subroutine finalize_interface
    subroutine cleanup_interface( self, params, build, cline )
        import :: flex_pca_strategy, parameters, builder, cmdline
        class(flex_pca_strategy), intent(inout) :: self
        type(parameters),         intent(inout) :: params
        type(builder),            intent(inout) :: build
        class(cmdline),           intent(inout) :: cline
    end subroutine cleanup_interface
end interface

contains

    function create_flex_pca_strategy( cline ) result( strategy )
        class(cmdline), intent(in) :: cline
        class(flex_pca_strategy), allocatable :: strategy
        integer :: nparts
        if( cline%defined('part') ) THROW_HARD('a flex_pca part runs through the worker commander (simple_exec prg=flex_pca_part)')
        nparts = 1
        if( cline%defined('nparts') ) nparts = cline%get_iarg('nparts')
        if( nparts == 0 )then
            call check_plan_keys(cline)
            if( cline%defined('infile') .or. cline%defined('pcafit') ) &
                &THROW_HARD('flex_pca nparts=0 requires a fresh single fit without infile or pcafit')
            if( cline%defined('mode') )then
                if( cline%get_carg('mode') /= 'single' ) THROW_HARD('flex_pca nparts=0 requires mode=single')
            endif
        endif
        if( nparts == 0 .or. nparts > 1 )then
            allocate(flex_pca_master_strategy :: strategy)
            select type(strategy)
                type is(flex_pca_master_strategy)
                    call set_worker_request(strategy%rounds,cline,nparts)
            end select
        else
            allocate(flex_pca_shmem_strategy :: strategy)
        endif
    end function create_flex_pca_strategy

    ! Preserve the request before substituting the master's team. The queue
    ! can only be resolved once the project is available.
    subroutine set_worker_request( rounds, cline, nparts )
        type(flex_pca_master_rounds), intent(inout) :: rounds
        class(cmdline),               intent(in)    :: cline
        integer,                      intent(in)    :: nparts
        integer :: request
        rounds%planned = nparts == 0
        request = 0
        if( cline%defined('nthr') ) request = cline%get_iarg('nthr')
        if( request < 0 ) THROW_HARD('flex_pca worker nthr must be zero or positive')
        if( cline%defined('infile') ) return
        if( cline%defined('script') )then
            if( cline%get_carg('script') == 'yes' ) return
        endif
        rounds%worker_request = request
    end subroutine set_worker_request

    subroutine check_cluster_layout( planned, absent )
        logical, intent(in) :: planned, absent
        if( planned ) THROW_HARD('flex_pca nparts=0 requires local resident workers')
        if( absent ) THROW_HARD('distributed flex_pca requires positive nthr on a cluster')
    end subroutine check_cluster_layout

    ! ------------------------------------------------------------------ shared memory

    subroutine shmem_initialize( self, params, build, cline )
        class(flex_pca_shmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        class(cmdline),                 intent(inout) :: cline
        call build%init_params_and_build_general_tbox(cline, params, do3d=.true.)
        call ensure_canonical_sigma_state(params, build, cline)
        ! a command-line pcafit pins the whole job to one independent half (two-job halfset fits)
        self%rounds%fit_sel = params%pcafit
    end subroutine shmem_initialize

    subroutine shmem_execute( self, params, build, cline )
        class(flex_pca_shmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        class(cmdline),                 intent(inout) :: cline
        type(flex_pca_application) :: app
        call app%run(params, build, cline, self%rounds)
    end subroutine shmem_execute

    subroutine shmem_finalize_run( self, params, build, cline )
        class(flex_pca_shmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        class(cmdline),                 intent(inout) :: cline
    end subroutine shmem_finalize_run

    subroutine shmem_cleanup( self, params, build, cline )
        class(flex_pca_shmem_strategy), intent(inout) :: self
        type(parameters),               intent(inout) :: params
        type(builder),                  intent(inout) :: build
        class(cmdline),                 intent(inout) :: cline
    end subroutine shmem_cleanup

    ! ------------------------------------------------------------------ distributed master

    subroutine master_initialize( self, params, build, cline )
        use simple_qsys_env, only: project_queue
        class(flex_pca_master_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
        type(string) :: queue
        ! Construct the master's scratch with its own team. The child command
        ! keeps the original worker request, including zero for even division.
        call set_master_threads(cline, 'FLEX_PCA', self%rounds%nthr_master)
        if( self%rounds%worker_request >= 0 ) call cline%set('nthr', self%rounds%nthr_master)
        call build%init_params_and_build_general_tbox(cline, params, do3d=.true.)
        if( self%rounds%worker_request >= 0 )then
            params%l_nthr_absent = self%rounds%worker_request == 0
            call cline%set('nthr',self%rounds%worker_request)
        endif
        ! Resolve once for validation, resource planning and the reconstruction child.
        queue = project_queue(params,build%spproj)
        params%qsys_name = queue%to_char()
        if( params%qsys_name /= 'local' ) call check_cluster_layout(self%rounds%planned,params%l_nthr_absent)
        if( params%mlx == 'yes' .and. .not.cline%defined('infile') )then
            if( self%rounds%worker_request < 0 .or. params%qsys_name /= 'local' .or. params%ngpus == 0 ) &
                &THROW_HARD('distributed flex_pca mlx=yes requires local resident workers and an enabled GPU')
        endif
        self%rounds%l_master = .true.
        self%rounds%fit_sel = params%pcafit
        self%rounds%nparts_run = params%nparts
        ! the rounds' pass of the parts' fits, the master's own
        allocate(self%rounds%exch)
    end subroutine master_initialize

    subroutine master_execute( self, params, build, cline )
        class(flex_pca_master_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
        type(flex_pca_application) :: app
        ! the master runs the shared-memory control flow; each distributable phase fans its
        ! particle partition out as one qsys round through self%rounds and reduces the parts
        if( L_BENCH_GLOB .and. .not. cline%defined('infile') ) call start_flex_records(self%rounds,params)
        app%plan_delivery = self%rounds%planned
        call app%run(params, build, cline, self%rounds)
        call finish_flex_records(self%rounds)
    end subroutine master_execute

    subroutine master_finalize_run( self, params, build, cline )
        class(flex_pca_master_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
    end subroutine master_finalize_run

    subroutine master_cleanup( self, params, build, cline )
        use simple_qsys_funs, only: qsys_cleanup
        class(flex_pca_master_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
        integer :: ipart
        type(qsys_lanes), pointer :: lanes_none
        if( allocated(self%rounds%part_params) )then
            do ipart = 1, size(self%rounds%part_params)
                call del_file(self%rounds%part_params(ipart)%get('pindfile'))
                call self%rounds%part_params(ipart)%kill
            end do
            deallocate(self%rounds%part_params)
        endif
        if( associated(self%rounds%lanes) )then
            nullify(lanes_none)
            call self%rounds%qenv%qscripts%set_lanes(lanes_none)
            call self%rounds%lanes%kill
            deallocate(self%rounds%lanes)
        endif
        call self%rounds%plan%kill
        call self%rounds%master%kill
        call self%rounds%worker%kill
        if( associated(self%rounds%exch) )then
            call self%rounds%exch%kill()
            deallocate(self%rounds%exch)
        endif
        call self%rounds%qenv%kill
        call self%rounds%job_descr%kill
        call qsys_cleanup(params)
        if( len_trim(self%rounds%part_dir) > 0 )then
            call simple_rmdir(self%rounds%part_dir) ! consumers delete every part after the reduce; the directory is empty
            call self%rounds%kill_artifacts
        endif
    end subroutine master_cleanup

    ! Partition the master's particle selection: one contiguous slice of pinds per part, written
    ! to flex_pca_particles_part<NN>.txt and handed to that part as pindfile= through part_params.
    ! Called once, after validation.
    subroutine master_plan_partitions( self, params, build, cline, pinds, rank, states )
        !$ use omp_lib, only: omp_set_num_threads
        class(flex_pca_master_rounds), intent(inout) :: self
        type(parameters),              intent(inout) :: params
        type(builder),                 intent(inout) :: build
        class(cmdline),                intent(inout) :: cline
        integer,                       intent(in)    :: pinds(:), rank, states
        type(string)    :: fname
        type(node)      :: survey
        type(allowance) :: allowed
        integer,          allocatable :: eo(:)
        character(len=:), allocatable :: why
        logical :: look_gpu
        character(len=:), allocatable :: parts_key
        integer :: ipart, first, last, nsel, numlen, rows(2), i, master_team
        nsel = size(pinds)
        if( nsel < 1 ) THROW_HARD('flex_pca plan_partitions: empty particle selection')
        if( params%split_mode /= 'even' ) THROW_HARD('flex_pca requires contiguous even partitions')
        self%nparts_run = min(self%nparts_run,nsel)
        look_gpu = self%worker_request >= 0 .and. params%mlx /= 'no' .and. params%ngpus /= 0 .and. &
            &params%qsys_name == 'local'
        if( .not. cline%defined('infile') )then
            allocate(eo(nsel))
            do i = 1, nsel
                eo(i) = build%spproj_field%get_eo(pinds(i))
            end do
            if( self%planned )then
                call survey%new(look_gpu,needs_kernels=.true.)
                call allowed%new(survey,params%ncpus,params%ngpus)
                call plan_flex(params,allowed,pinds,eo,rank,states,self%worker_request,self%plan,self%worker,self%master, &
                    &nsym=build%pgrpsyms%get_nsym())
                if( .not. self%plan%fits() )then
                    write(logfhandle,'(A,I0)') '>>> FLEX_PCA available host bytes=',allowed%host_bytes()
                    THROW_HARD('flex_pca cannot plan: '//self%plan%why_not())
                endif
                self%nparts_run = self%plan%parts()
                params%ncunits = self%plan%lanes()
                call allowed%kill
                call survey%kill
            else
                if( .not. flex_partition_valid(pinds,eo,self%nparts_run,rows,why) ) THROW_HARD('flex_pca: '//why)
                ! a fixed layout on resident lanes: the plan of the given lanes, whose room a shared exchange may
                ! take, on the survey without the GPU probe
                if( self%worker_request >= 0 .and. params%qsys_name == 'local' )then
                    call survey%new(.false.)
                    call allowed%new(survey,params%ncpus,0)
                    call plan_flex(params,allowed,pinds,eo,rank,states,self%worker_request,self%plan,self%worker, &
                        &self%master,nsym=build%pgrpsyms%get_nsym(),nlanes=max(1,min(params%ncunits,self%nparts_run)))
                    call allowed%kill
                    call survey%kill
                endif
            endif
            if( L_BENCH_GLOB ) call write_resources_survey(params%ncpus,params%ngpus,look_gpu .and. self%planned)
        endif
        params%nparts = self%nparts_run
        numlen = len(int2str(self%nparts_run))
        if( .not. self%planned ) numlen = max(numlen,params%numlen)
        params%numlen = numlen
        call cline%set('nparts',self%nparts_run)
        master_team = params%nthr
        ! qsys uses params%nthr for an explicit team. With no request it
        ! divides the capped node over the actual concurrent lanes.
        if( self%worker_request > 0 ) params%nthr = self%worker_request
        if( self%worker_request >= 0 .and. params%qsys_name == 'local' )then
            call self%qenv%new(params,self%nparts_run,numlen=numlen,nptcls=nsel)
        else
            call self%qenv%new(params,self%nparts_run,numlen=numlen,nptcls=nsel,qsys_nthr=params%nthr)
        endif
        params%nthr = master_team
        if( .not. self%qenv%runs_resident() ) call check_cluster_layout(self%planned,params%l_nthr_absent)
        if( self%planned )then
            allocate(self%lanes)
            call self%plan%fill_lanes(self%lanes)
            call self%qenv%qscripts%set_lanes(self%lanes)
        endif
        call ensure_canonical_sigma_state(params,build,cline)
        !$ call omp_set_num_threads(master_team)
        nthr_glob = master_team
        call cline%gen_job_descr(self%job_descr,prg=string('flex_pca'))
        call self%job_descr%set('mkdir','no')
        parts_key = 'no'
        if( self%planned )then
            parts_key = parts_mlx_key(params%mlx,planned_gpu=self%plan%on_gpu())
            self%solve_on_gpu = self%master%device_bytes(MAXIMGBATCHSZ) > 0
            if( parts_key == 'yes' .and. .not.self%solve_on_gpu ) &
                &write(logfhandle,'(a)') '>>> FLEX master solve on CPU: device or memory limit'
        else if( look_gpu .and. self%qenv%runs_resident() )then
            parts_key = parts_mlx_key(params%mlx)
            self%solve_on_gpu = parts_key == 'yes'
            call self%job_descr%set('ncunits',int2str(gpu_share_count(params%nparts,params%ncunits)))
        endif
        if( params%mlx == 'yes' .and. .not.cline%defined('infile') .and. .not.self%solve_on_gpu ) &
            &THROW_HARD('distributed flex_pca mlx=yes requires GPU workers and master solve')
        call self%job_descr%set('mlx',parts_key)
        call self%job_descr%set('numlen',int2str(numlen))
        self%part_dir = flex_pca_local_part_dir(params,self%nparts_run)
        if( len_trim(self%part_dir) > 0 )then
            call simple_mkdir(self%part_dir)
            call self%set_part_dir(self%part_dir)
            write(logfhandle,'(A,A)') '>>> DISTRIBUTED FLEX_PCA: part files on local scratch ',trim(self%part_dir)
        endif
        if( allocated(self%part_params) ) deallocate(self%part_params)
        allocate(self%part_params(self%nparts_run))
        if( allocated(self%part_ends) ) deallocate(self%part_ends)
        allocate(self%part_ends(self%nparts_run))
        do ipart = 1, self%nparts_run
            first = self%qenv%parts(ipart,1)
            last  = self%qenv%parts(ipart,2)
            ! a part's rows of each fit are the fit's particles up to the slice's last; a fit folds the slices in order
            self%part_ends(ipart) = maxval(pinds(first:last))
            if( ipart > 1 .and. .not. cline%defined('infile') )then
                if( minval(pinds(first:last)) <= self%part_ends(ipart-1) ) &
                    &THROW_HARD('flex_pca: the parts'' slices of the selection overlap in particle ids')
            endif
            fname = string('flex_pca_particles_part')//int2str_pad(ipart,numlen)//TXT_EXT
            call arr2txtfile(pinds(first:last), fname)
            call self%part_params(ipart)%new(1)
            call self%part_params(ipart)%set('pindfile', fname%to_char())
            call fname%kill
        end do
        ! The first setup inherits the canonical sigma bootstrap, queue and device probe.
        ! Their storage is already live before the fit allocates its two models.
        if( associated(self%report) ) self%sizes%held = max(self%sizes%held,flex_current_bytes())
        call self%job_descr%set('nparts', int2str(self%nparts_run))
        write(logfhandle,'(A,I0,A,I0,A)') '>>> FLEX_PCA partitioned ',nsel,' selected particles over ', &
            &self%nparts_run,' parts (one index list per part)'
        call flush(logfhandle)
    end subroutine master_plan_partitions

    ! the lanes of a round: as many as the round's demands fit in the node's headroom now; none stops the run
    subroutine admit_round( self, params )
        class(flex_pca_master_rounds), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        type(node)      :: survey
        type(allowance) :: allowed
        integer         :: n
        character(len=:), allocatable :: why
        call survey%new(.false.)
        call allowed%new(survey,params%ncpus,0)
        n = admit_flex(self%plan,allowed%host_bytes(),self%worker,self%master, &
            &flex_current_bytes(),survey%waiting_bytes())
        if( n == 0 )then
            write(logfhandle,'(A,I0)') '>>> FLEX_PCA available host bytes=',self%plan%headroom_bytes()
            why = 'flex_pca no lane fits current host headroom. Largest worker term: '// &
                &self%worker%largest_term(MAXIMGBATCHSZ,self%plan%lane_threads())//', master: '// &
                &self%master%largest_term(MAXIMGBATCHSZ,params%nthr)
            THROW_HARD(why)
        endif
        call allowed%kill
        call survey%kill
    end subroutine admit_round

    ! round iter's admitted lanes, beside the exchange the plan holds, into the lane table the parts read their share
    ! from; the plan logged and recorded
    subroutine fill_round_lanes( self, params, iter )
        class(flex_pca_master_rounds), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        integer,                       intent(in)    :: iter
        type(allocation_record) :: rec
        call self%plan%fill_lanes(self%lanes)
        call self%plan%allocation(rec)
        if( L_BENCH_GLOB ) call write_resources_plan(iter,self%plan%describe(),params%nthr)
        write(logfhandle,'(A,A)') '>>> FLEX_PCA PLAN ',self%plan%describe()
        write(logfhandle,'(A,/,A)') '>>> FLEX_PCA JOB sent',rec%to_text()
        call rec%kill
    end subroutine fill_round_lanes

    ! The round's pass of the parts' slots of layouts, after the admission: in shared memory where the parts run on
    ! resident lanes, the fit repeats the round (a budget above one iteration) and the backing fits the room beside
    ! the lanes and the master, or the pool holds it from an earlier round; on files otherwise, under the parts' names
    subroutine begin_round_parts( self, params, req, layouts )
        class(flex_pca_master_rounds), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        type(flex_stage_request),      intent(in)    :: req
        type(part_layout),             intent(in)    :: layouts(:,:)
        type(shared_memory), pointer     :: backing
        type(string),        allocatable :: fnames(:,:)
        integer :: ipart
        ! only a planned layout holds the backing beside its lanes
        if( self%planned )then
            call choose_exchange_carrier(self%qenv, exchange_bytes(layouts), self%plan%exchange_room(), req%maxits > 1, &
                &backing, self%plan)
        else
            call choose_exchange_carrier(self%qenv, exchange_bytes(layouts), self%plan%exchange_room(), req%maxits > 1, &
                &backing)
        endif
        allocate(fnames(1,self%nparts_run))
        do ipart = 1, self%nparts_run
            fnames(1,ipart) = self%part_fname('probe', ipart, params%numlen)
        end do
        call self%exch%begin_pass(layouts, fnames, backing)
    end subroutine begin_round_parts

    ! One qsys round. The request's control state travels in job_descr under registered keys
    ! (the refine3D idiom): stage, pcafit, which_iter (the global EM iteration), maxits (the
    ! budget) and nfits (1 single fit, 2 paired halves). extra_params=params has the scheduler
    ! clear the previous round's sentinels itself. With layouts the parts publish into the round's
    ! pass, begun after the admission and sealed when every part is done.
    subroutine master_run_stage( self, params, req, layouts )
        class(flex_pca_master_rounds), intent(inout) :: self
        type(parameters),              intent(in)    :: params
        type(flex_stage_request),      intent(in)    :: req
        type(part_layout), optional,   intent(in)    :: layouts(:,:)
        integer(timer_int_kind) :: t_round
        if( .not. allocated(self%part_params) ) THROW_HARD('flex_pca run_stage before plan_partitions')
        ! a planned layout admits the lanes this round's demands fit in the headroom now; the carrier of the parts
        ! follows the admission, and the lanes' shares follow both
        if( self%planned ) call admit_round(self,params)
        if( present(layouts) ) call begin_round_parts(self,params,req,layouts)
        if( self%planned ) call fill_round_lanes(self,params,req%which_iter)
        t_round = tic()
        call self%job_descr%set('stage',      int2str(req%stage))
        call self%job_descr%set('pcafit',     int2str(self%fit_sel))
        call self%job_descr%set('which_iter', int2str(req%which_iter))
        call self%job_descr%set('maxits',     int2str(req%maxits))
        call self%job_descr%set('nfits',      int2str(req%nfits))
        write(logfhandle,'(A,A,A,I0,A)') '>>> FLEX_PCA distributing ',trim(req%label),' over ',self%nparts_run,' parts'
        call flush(logfhandle)
        call self%qenv%gen_scripts_and_schedule_jobs(self%job_descr, part_params=self%part_params, &
            &extra_params=params, exchange=self%exch)
        ! every part published every fit before anything reads them
        if( present(layouts) ) call self%exch%seal()
        write(logfhandle,'(A,A,A,F8.1)') '>>> FLEX_PCA ',trim(req%label),' qsys round seconds=',toc(t_round)
        call flush(logfhandle)
    end subroutine master_run_stage

    ! ------------------------------------------------------------------ distributed worker

    ! A worker runs in the master's directory (mkdir=no), takes its particle list (pindfile=) and
    ! its round state (stage, which_iter, maxits, nfits, pcafit) from the master's job_descr, and
    ! never re-derives a master decision.
    subroutine worker_initialize( self, params, build, cline )
        class(flex_pca_worker_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
        type(allocation_record) :: rec, expected
        integer                 :: status
        if( .not. cline%defined('part') )     THROW_HARD('part= must be defined for flex_pca worker execution')
        if( .not. cline%defined('stage') )    THROW_HARD('stage= must be defined for flex_pca worker execution')
        if( .not. cline%defined('pindfile') ) THROW_HARD('pindfile= (the part''s particle list) must be defined for flex_pca worker execution')
        call cline%set('mkdir', 'no')
        call build%init_params_and_build_general_tbox(cline, params, do3d=.true.)
        self%rounds%gpu_shares = 0
        self%rounds%cache_cap = -1
        self%rounds%device_cap = -1
        if( params%mlx == 'auto' ) THROW_HARD('FLEX worker route must be resolved by the master')
        call rec%read_part(status)
        ! a planned part may hold what its plan granted it beyond its demand; another half its share of the node
        if( status == 0 )then
            self%planes_room = max(0_int64, rec%store_bytes())
        else
            self%planes_room = ptcl_buffer_budget(params, build%spproj)/2_int64
        endif
        if( status == 0 )then
            if( params%mlx == 'yes' )then
                if( rec%gpu_lanes() < 1 .or. rec%gpu_lanes() > params%nparts .or. rec%cache_bytes() < 0 .or. &
                    &rec%device_bytes() <= rec%cache_bytes() ) THROW_HARD('FLEX worker received invalid GPU limits')
                self%rounds%gpu_shares = rec%gpu_lanes()
                self%rounds%cache_cap = rec%cache_bytes()
                self%rounds%device_cap = rec%device_bytes()
                call expected%new(.true.,params%nthr,rec%host_bytes(),rec%store_bytes(),rec%device_bytes(), &
                    &rec%cache_bytes(),rec%gpu_lanes(),MAXIMGBATCHSZ)
            else
                call expected%new(.false.,params%nthr,rec%host_bytes(),rec%store_bytes(),0_int64,0_int64,0,MAXIMGBATCHSZ)
            endif
            if( rec%to_text() /= expected%to_text() ) THROW_HARD('FLEX worker team or limits disagree with the JOB')
            write(logfhandle,'(A,/,A)') '>>> FLEX_PCA JOB received',rec%to_text()
            call expected%kill
        else if( len_trim(resident_job_allocation()) > 0 )then
            THROW_HARD('FLEX worker received an incomplete JOB allocation')
        else if( params%mlx == 'yes' )then
            self%rounds%gpu_shares = gpu_share_count(params%nparts,params%ncunits)
        endif
        call rec%kill
        select case(params%stage)
            case(PCA_STAGE_PROBE, PCA_STAGE_FULLSET, PCA_STAGE_EMBED)
            case default
                THROW_HARD('invalid flex_pca worker stage')
        end select
        self%rounds%l_worker = .true.
        self%rounds%fit_sel  = params%pcafit
        ! the part publishes through the exchange of its JOB: shared memory where its master chose it, else files
        self%rounds%exch => resident_job_exchange()
        ! adopt the master's node-local part directory (same derivation, same node, same cwd)
        call self%rounds%set_part_dir(flex_pca_local_part_dir(params, params%nparts))
        write(logfhandle,'(A,I0,A,I0,A,I0)') '>>> FLEX_PCA (WORKER) part=',params%part, &
            &' stage=',params%stage,' fit=',self%rounds%fit_sel
        call flush(logfhandle)
    end subroutine worker_initialize

    subroutine worker_execute( self, params, build, cline )
        use simple_qsys_funs, only: qsys_declare_part_finished
        class(flex_pca_worker_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
        type(flex_pca_application) :: app
        if( L_BENCH_GLOB .and. params%stage /= PCA_STAGE_EMBED ) call start_flex_records(self%rounds,params)
        app%planes_room = self%planes_room
        call app%run_worker(params, build, cline, self%rounds)
        call finish_flex_records(self%rounds)
        call qsys_declare_part_finished(params, string('simple_flex_pca_strategy :: worker_execute'))
    end subroutine worker_execute

    subroutine worker_finalize_run( self, params, build, cline )
        class(flex_pca_worker_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
    end subroutine worker_finalize_run

    subroutine worker_cleanup( self, params, build, cline )
        class(flex_pca_worker_strategy), intent(inout) :: self
        type(parameters),                intent(inout) :: params
        type(builder),                   intent(inout) :: build
        class(cmdline),                  intent(inout) :: cline
    end subroutine worker_cleanup

end module simple_flex_pca_strategy
