!@descr: flex_pca project gateway: the one owner of what the run reads from and writes into the project
!
! Selection and validation of the run's particles, the even/odd repair the master persists for its
! workers, the canonical sigma2 load with the master/worker pin, and the deliveries a non-worker
! writes into the run's project at publish (the mkdir=yes copy, or the caller's own project under
! mkdir=no, as refine3D_states runs it): the state weight set and embedding entry (out), the hard
! state labels (ptcl3D), and the state maps reconstructed from that set as vol and FSC entries (out).
module simple_flex_pca_project_gateway
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use simple_core_module_api,        only: fclose, file_exists, fileiochk, fopen, logfhandle, nlines, simple_exception, string, tiny
use simple_builder,                only: builder
use simple_cmdline,                only: cmdline
use simple_parameters,             only: parameters
use simple_sp_project,             only: sp_project
use simple_sigma2_files,           only: load_sigma2
use simple_flex_pca_rounds,        only: flex_pca_rounds
use simple_state_weight_set,       only: state_weight_set, STATE_WEIGHTS_KIND_PARTITION
use simple_eo_partition,           only: ensure_field_halves
implicit none
private
#include "simple_local_flags.inc"

public :: validate_covariance_inputs, ensure_canonical_sigma_state, load_and_validate_sigma
public :: write_state_weight_set, write_discrete_state_project, register_embedding_artifact
public :: deliver_state_maps

character(len=*), parameter :: SIGMA_STATE_FNAME = 'flex_pca_sigma_state.txt'
! the most parts a planned delivery on the GPU asks for: each writes its own raw sums of every state to disk, and
! more cost more in files than their insertions gain
integer,          parameter :: DELIVERY_NPARTS   = 4

contains

    ! Read a part's particle-index list (one integer per line, as written by the master's
    ! flex_pca_plan_partitions through arr2txtfile).
    subroutine read_pind_list( fname, pinds, nptcls )
        character(len=*),     intent(in)  :: fname
        integer, allocatable, intent(out) :: pinds(:)
        integer,              intent(out) :: nptcls
        type(string) :: fn
        integer      :: funit, io_stat, i, n
        fn = trim(fname)
        if( .not. file_exists(fn) ) THROW_HARD('flex_pca worker: particle list not found: '//trim(fname))
        n = nlines(fn)
        if( n < 1 ) THROW_HARD('flex_pca worker: empty particle list: '//trim(fname))
        allocate(pinds(n))
        call fopen(funit, file=fn, action='READ', status='OLD', iostat=io_stat)
        call fileiochk('read_pind_list', io_stat)
        do i = 1, n
            read(funit,*) pinds(i)
        end do
        call fclose(funit)
        call fn%kill
        nptcls = n
    end subroutine read_pind_list

    subroutine validate_covariance_inputs( params, l_vol1_explicit, l_pindfile, build, pinds, nptcls, rounds )
        class(flex_pca_rounds), intent(inout) :: rounds
        type(parameters),       intent(inout) :: params
        logical,                intent(in)    :: l_vol1_explicit, l_pindfile
        type(builder),          intent(inout) :: build
        integer, allocatable,   intent(out)   :: pinds(:)
        integer,                intent(out)   :: nptcls
        integer, allocatable :: sel(:)
        integer :: q, i, cnt, ihalf
        if( trim(params%oritype) /= 'ptcl3D' ) THROW_HARD('flex_pca requires oritype=ptcl3D')
        if( .not. l_vol1_explicit )then
            THROW_HARD('flex_pca requires a consensus mean map: pass vol1 or register one in the project out segment')
        endif
        ! a run writes its state labels into its project, so a rerun must start from the original
        ! project (a subset is selected with pindfile=, never with the labels)
        if( build%spproj_field%get_n('state') /= 1 ) THROW_HARD('flex_pca works on one population but the project carries several state labels (a delivered copy): rerun from the original project, selecting particles with pindfile= if needed')
        if( l_pindfile )then
            ! a distributed worker takes the master's partition as it was planned: its own
            ! particle-index list, never a re-derivation of the selection from fromp/top
            call read_pind_list(params%pindfile%to_char(), pinds, nptcls)
            write(logfhandle,'(A,I0,A,A)') '>>> FLEX_PCA (WORKER) ',nptcls,' particles from ', &
                &params%pindfile%to_char()
            call flush(logfhandle)
        else
            ! not sample4rec: its updatecnt > 0 condition belongs to trailing reconstruction
            allocate(sel(max(0, params%top - params%fromp + 1)))
            cnt = 0
            do i = params%fromp, params%top
                if( build%spproj_field%get_state(i) > 0 )then
                    cnt = cnt + 1; sel(cnt) = i
                endif
            end do
            nptcls = cnt
            if( allocated(pinds) ) deallocate(pinds)
            allocate(pinds(nptcls), source=sel(1:nptcls))
            deallocate(sel)
        endif
        if( .not. rounds%is_worker() .and. nptcls < 100 ) THROW_HARD('flex_pca requires at least 100 active particles')
        if( build%spproj%os_ptcl2D%get_noris() > 0 .and. &
            &build%spproj%os_ptcl2D%get_noris() /= build%spproj%os_ptcl3D%get_noris() ) &
            &THROW_HARD('flex_pca requires matching ptcl2D and ptcl3D rows')
        ! the project's partition labels what has no halves when the split is degenerate. MASTER-ONLY and
        ! persisted by the partition: a worker counts over its own range and only checks.
        if( rounds%is_worker() )then
            if( count([(build%spproj_field%get_eo(pinds(q))==0,q=1,nptcls)]) < 1 .or. &
                &count([(build%spproj_field%get_eo(pinds(q))==1,q=1,nptcls)]) < 1 )then
                THROW_HARD('flex_pca worker sees a degenerate eo split; the master did not persist its repair')
            endif
        else if( count([(build%spproj_field%get_eo(pinds(q))==0,q=1,nptcls)]) < 20 .or. &
            &count([(build%spproj_field%get_eo(pinds(q))==1,q=1,nptcls)]) < 20 )then
            write(logfhandle,'(A)') '>>> FLEX_PCA project eo is degenerate; completing the project partition'
            call ensure_field_halves(build%spproj, params%oritype, params%projfile)
        endif
        ! every selected particle in a half: an eo=-1 row stops (get_half), as in the class sums
        do q = 1, nptcls
            ihalf = build%spproj_field%get_half(pinds(q))
        end do
        if( rounds%is_worker() ) return
        if( count([(build%spproj_field%get_eo(pinds(q))==0,q=1,nptcls)]) < 20 .or. &
            &count([(build%spproj_field%get_eo(pinds(q))==1,q=1,nptcls)]) < 20 ) &
            &THROW_HARD('flex_pca requires populated even and odd halfsets')
    end subroutine validate_covariance_inputs

    ! The canonical sigma2 state through the one rebuild entry (simple_sigma2_bootstrap), before any
    ! part command line is generated; the master and shared-memory roles only, workers consume what
    ! it committed.
    subroutine ensure_canonical_sigma_state( params, build, cline )
        use simple_core_module_api,  only: OBJFUN_EUCLID
        use simple_sigma2_bootstrap, only: ensure_sigma2_for_iteration
        type(parameters), intent(in)    :: params
        type(builder),    intent(inout) :: build
        class(cmdline),   intent(in)    :: cline
        logical :: l_bootstrapped
        if( params%cc_objfun /= OBJFUN_EUCLID ) return
        call ensure_sigma2_for_iteration(cline, params%projfile, 'ptcl3D', 1, params%box, params%smpd, &
            &'FLEX_PCA SIGMA', l_bootstrapped)
        if( l_bootstrapped ) call build%spproj%read_segment('projinfo', params%projfile)
    end subroutine ensure_canonical_sigma_state

    subroutine load_and_validate_sigma( params, build, cline, loaded, rounds )
        class(flex_pca_rounds), intent(inout) :: rounds
        type(parameters),       intent(inout) :: params
        type(builder),          intent(inout) :: build
        class(cmdline),         intent(inout) :: cline
        logical,                intent(out)   :: loaded
        call load_sigma2(params, build%pftc, build%esig, build%spproj, build%spproj_field, loaded)
        if( .not. loaded )then
            ! gen_fplane4rec follows norm_noise_taper_edge_pad_fft, so a unit spectrum is the correct
            ! fallback; esig%new also registers the spectra with the polar calculator
            call build%esig%new(params, build%pftc, string('flex_pca_unit_sigma2.dat'), params%box)
            build%esig%sigma2_noise = 1.0
            call build%pftc%memoize_sigma2_weights
            loaded = .true.
            write(logfhandle,'(A)') '>>> FLEX_PCA SIGMA: using unit white-noise spectrum after background normalization'
        endif
        if( any(.not. ieee_is_finite(build%esig%sigma2_noise)) .or. any(build%esig%sigma2_noise <= TINY) )then
            THROW_HARD('flex_pca found a nonpositive or nonfinite sigma2 value')
        endif
        params%ml_reg   = 'yes'
        params%l_ml_reg = .true.
        call cline%set('ml_reg','yes')
        ! Pin the sigma2 decision across the master/worker boundary (see write_sigma_state).
        if( rounds%is_master() )then
            call write_sigma_state(loaded)
        else if( rounds%is_worker() )then
            call check_sigma_state(loaded)
        endif
    end subroutine load_and_validate_sigma

    ! Whether the master resolved real sigma2 spectra or fell back to the unit white-noise spectrum.
    ! Discovery is re-run independently in every worker, and a worker that resolves it differently
    ! whitens against a different noise model -- which changes every inner product without any error
    ! being raised, because both outcomes are individually legitimate. Pin it and make workers assert.
    subroutine write_sigma_state( loaded )
        logical, intent(in) :: loaded
        integer :: funit, io_stat
        call fopen(funit, file=string(SIGMA_STATE_FNAME), action='WRITE', status='REPLACE', iostat=io_stat)
        call fileiochk('write_sigma_state; open', io_stat)
        write(funit,'(L1)') loaded
        call fclose(funit)
    end subroutine write_sigma_state

    subroutine check_sigma_state( loaded )
        logical, intent(in) :: loaded
        integer :: funit, io_stat
        logical :: loaded_master
        if( .not. file_exists(string(SIGMA_STATE_FNAME)) )then
            THROW_HARD('flex_pca worker found no flex_pca_sigma_state.txt from the master')
        endif
        call fopen(funit, file=string(SIGMA_STATE_FNAME), action='READ', status='OLD', iostat=io_stat)
        call fileiochk('check_sigma_state; open', io_stat)
        read(funit,'(L1)') loaded_master
        call fclose(funit)
        if( loaded_master .neqv. loaded )then
            THROW_HARD('flex_pca worker resolved sigma2 differently from the master; the parts would be whitened against different noise models')
        endif
    end subroutine check_sigma_state

    !  The delivered weight table as the project's state weight set (simple_state_weight_set): one
    !  file per state over every project row (zero outside the selection) with the hard labels, a
    !  manifest published last, registered in the out segment of the run's project (params%projfile).
    subroutine write_state_weight_set( params, build, pinds, weights, labels )
        type(parameters), intent(in)    :: params
        type(builder),    intent(inout) :: build
        integer,          intent(in)    :: pinds(:), labels(:)
        real,             intent(in)    :: weights(:,:)
        type(state_weight_set) :: weight_set
        call weight_set%publish(build%spproj, build%spproj_field, params%projfile, pinds, weights, labels, &
            &'flex_pca')
        write(logfhandle,'(A,I0,A,I0,A,I0,A,A)') '>>> FLEX_PCA STATE WEIGHT SET PUBLISHED: generation ', &
            &weight_set%get_generation(), ', ', weight_set%get_nptcls(), ' particles x ', weight_set%get_nstates(), &
            &' states, kind ', merge('partition', 'kernel   ', weight_set%get_kind() == STATE_WEIGHTS_KIND_PARTITION)
        call flush(logfhandle)
        call weight_set%kill
    end subroutine write_state_weight_set

    !  The run's embedding artifact as the project's out-segment entry flex_embedding (absolute path), so
    !  consumers find it through the project; written with the out segment. No artifact, no entry.
    subroutine register_embedding_artifact( params, build, fname )
        use simple_syslib, only: simple_abspath
        class(parameters), intent(in)    :: params
        class(builder),    intent(inout) :: build
        character(len=*),  intent(in)    :: fname
        type(string) :: path
        integer      :: ind
        if( .not. file_exists(fname) ) return
        path = simple_abspath(fname)
        call build%spproj%add_entry2os_out('flex_embedding', ind)
        call build%spproj%os_out%set(ind, 'imgkind',        'flex_embedding')
        call build%spproj%os_out%set(ind, 'flex_embedding', path%to_char())
        call build%spproj%write_segment_inside('out', params%projfile)
        write(logfhandle,'(A,A)') '>>> FLEX_PCA EMBEDDING ARTIFACT REGISTERED: ', path%to_char()
        call path%kill
    end subroutine register_embedding_artifact

    !  Write the hard state assignment INTO the run's own project: ptcl3D/state carries each embedded
    !  particle's label, 0 elsewhere. Judge the clusters independently of the kernel-weighted backend with
    !      simple_exec prg=reconstruct3D projfile=<projfile> nstates=<nstates>
    !  projfile is the run's project: the copy mkdir=yes made, or under mkdir=no the caller's own
    !  (refine3D_states reads these labels back). MUTATES the live field, so it must run after every
    !  stage that reads the input particle selection, and on the master only.
    subroutine write_discrete_state_project( spproj, pinds, labels, nstates, projfile )
        type(sp_project), intent(inout) :: spproj
        integer,          intent(in)    :: pinds(:), labels(:), nstates
        type(string),     intent(in)    :: projfile
        logical, allocatable :: assigned(:)
        integer :: i, iptcl, state, nptcls, nexcluded
        if( size(pinds) < 1 .or. size(labels) /= size(pinds) .or. nstates < 1 ) &
            &THROW_HARD('invalid flex_pca discrete-state assignment')
        if( len_trim(projfile%to_char()) == 0 ) THROW_HARD('flex_pca discrete-state project file is empty')
        nptcls = spproj%os_ptcl3D%get_noris()
        ! validate BEFORE mutating: this overwrites the live project field rather than a private copy,
        ! so a mid-loop abort would leave the input selection half-replaced
        allocate(assigned(nptcls), source=.false.)
        nexcluded = 0
        do i = 1,size(pinds)
            iptcl = pinds(i)
            state = labels(i)
            if( iptcl < 1 .or. iptcl > nptcls ) THROW_HARD('flex_pca discrete-state particle index outside project')
            if( assigned(iptcl) ) THROW_HARD('duplicate particle in flex_pca discrete-state assignment')
            if( state > nstates ) THROW_HARD('flex_pca discrete-state label outside state range')
            if( state < 1 ) nexcluded = nexcluded + 1
            assigned(iptcl) = .true.
        end do
        do iptcl = 1,nptcls
            call spproj%os_ptcl3D%set_state(iptcl,0)
        end do
        do i = 1,size(pinds)
            if( labels(i) >= 1 ) call spproj%os_ptcl3D%set_state(pinds(i),labels(i))
        end do
        ! ptcl3D only, as refine3D does for nstates>1: a state INDEX carries no ptcl2D meaning, and only
        ! selection (0/1) is mirrored across the two segments
        call spproj%write_segment_inside('ptcl3D', projfile)
        write(logfhandle,'(A,A)') '>>> FLEX_PCA HARD STATES WRITTEN TO: ',projfile%to_char()
        do state = 1,nstates
            write(logfhandle,'(A,I0,A,I0)') '>>> FLEX_PCA DISCRETE-STATE state=',state, &
                &' population=',count(labels==state)
        end do
        if( nexcluded > 0 ) write(logfhandle,'(A,I0)') &
            &'>>> FLEX_PCA DISCRETE-STATE unassigned particles left at state=0: ',nexcluded
        write(logfhandle,'(A,A,A,I0)') '>>> RECONSTRUCT WITH: simple_exec prg=reconstruct3D projfile=', &
            &projfile%to_char(),' nstates=',nstates
        call flush(logfhandle)
        deallocate(assigned)
    end subroutine write_discrete_state_project

    ! The delivered state maps (the native box, as reconstruct3D does): reconstruct3D
    ! with m_estimator=flex from the weight set just published, in this process and directory, then
    ! registered as the project's ordinary vol and FSC entries of every state; the vol and FSC
    ! entries of states it does not deliver, and an earlier release's vol_flex entries, are removed.
    ! The reconstruction takes the run's mlx key; planned: its lanes are planned here, not the fit's
    subroutine deliver_state_maps( params, build, nstates, rounds, planned )
        use simple_rec3D_strategy,  only: run_rec3D
        use simple_refine3D_fnames, only: refine3D_state_vol_fname, refine3D_fsc_fname
        use simple_syslib,          only: simple_abspath
        class(parameters),      intent(inout) :: params
        class(builder),         intent(inout) :: build
        integer,                intent(in)    :: nstates
        class(flex_pca_rounds), intent(in)    :: rounds
        logical,                intent(in)    :: planned
        type(cmdline) :: cline_rec
        type(string)  :: vol_fname, fsc_fname, route_key
        integer       :: state, nstates_out
        call cline_rec%set('prg',         'reconstruct3D')
        call cline_rec%set('projfile',    params%projfile%to_char())
        call cline_rec%set('mkdir',       'no')
        call cline_rec%set('oritype',     'ptcl3D')
        call cline_rec%set('nstates',     nstates)
        call cline_rec%set('m_estimator', 'flex')
        call cline_rec%set('mskdiam',     params%mskdiam)
        call cline_rec%set('pgrp',        trim(params%pgrp))
        call cline_rec%set('objfun',      trim(params%objfun))
        call cline_rec%set('nthr', params%nthr)
        if( rounds%worker_request >= 0 )then
            call cline_rec%set('nthr', rounds%worker_request)
            call cline_rec%set('ncpus', params%ncpus)
            if( params%ngpus >= 0 ) call cline_rec%set('ngpus', params%ngpus)
            call cline_rec%set('ncunits', params%ncunits)
        endif
        if( rounds%distributed() )then
            call cline_rec%set('nparts', rounds%nparts())
            call cline_rec%set('qsys_name', trim(params%qsys_name))
        endif
        call cline_rec%set('mlx', trim(params%mlx))
        ! this node's GPU says nothing of a cluster's
        if( params%mlx == 'auto' .and. rounds%distributed() .and. params%qsys_name /= 'local' ) call cline_rec%set('mlx', 'no')
        if( planned ) call plan_delivery(params, nstates, rounds%worker_request, cline_rec)
        if( params%rec_states_box > 0 ) call cline_rec%set('box_crop', params%rec_states_box)
        ! the run's solver controls carry over to its delivered maps
        call cline_rec%set('maxits_rec',  params%maxits_rec)
        call cline_rec%set('rtol',        params%rtol)
        route_key = cline_rec%get_carg('mlx')
        write(logfhandle,'(A,I0,A)') '>>> FLEX_PCA DELIVERED STATE MAPS: reconstruct3D m_estimator=flex nstates=', nstates, &
            &' from the published state weight set, mlx='//route_key%to_char()
        call flush(logfhandle)
        call run_rec3D(cline_rec)
        call cline_rec%kill
        ! the reconstruction updated the project file: register on top of what it holds
        call build%spproj%read_segment('out', params%projfile)
        nstates_out = 0
        if( build%spproj%os_out%get_noris() > 0 ) nstates_out = build%spproj%os_out%get_n('state')
        do state = 1, max(nstates, nstates_out)
            call build%spproj%remove_entry_from_osout('vol_flex', state)
            vol_fname = refine3D_state_vol_fname(state)
            fsc_fname = refine3D_fsc_fname(state)
            if( state > nstates .or. .not. file_exists(vol_fname) .or. .not. file_exists(fsc_fname) )then
                call build%spproj%remove_entry_from_osout('vol', state)
                call build%spproj%remove_entry_from_osout('fsc', state)
                if( state <= nstates ) write(logfhandle,'(A,I0,A)') '>>> FLEX_PCA state ', state, &
                    &' has no delivered map; not registered'
                cycle
            endif
            vol_fname = simple_abspath(vol_fname)
            if( params%rec_states_box > 0 )then
                call build%spproj%add_vol2os_out(vol_fname, params%smpd * real(params%box) / real(params%rec_states_box), &
                    &state, 'vol', box=params%rec_states_box)
                call build%spproj%add_fsc2os_out(fsc_fname, state, params%rec_states_box)
            else
                call build%spproj%add_vol2os_out(vol_fname, params%smpd, state, 'vol', box=params%box)
                call build%spproj%add_fsc2os_out(fsc_fname, state, params%box)
            endif
        end do
        call build%spproj%write_segment_inside('out', params%projfile)
        call vol_fname%kill
        call fsc_fname%kill
        call route_key%kill
    end subroutine deliver_state_maps

    ! The delivery's layout on this node: nstates maps at the particles' box, once the fit's memory is back,
    ! with worker_nthr threads a lane (0 divides the cores, on the GPU over at most DELIVERY_NPARTS lanes). Without a
    ! fitting GPU lane, yes stops and auto takes the CPU
    subroutine plan_delivery( params, nstates, worker_nthr, cline_rec )
        use simple_refine3D_demand, only: plan_children
        use simple_resource_plan,   only: resource_plan
        use simple_master_layout,   only: master_threads
        class(parameters), intent(inout) :: params
        integer,           intent(in)    :: nstates, worker_nthr
        class(cmdline),    intent(inout) :: cline_rec
        type(resource_plan) :: plan
        character(len=:), allocatable :: why
        integer :: nthr_master, nstates_run, box
        logical :: l_absent, l_capped
        ! the maps' box, not the fit's crop
        box = params%box
        if( params%rec_states_box > 0 ) box = params%rec_states_box
        nthr_master = params%nthr
        l_absent    = params%l_nthr_absent
        nstates_run = params%nstates
        ! the run's own nstates is one: the assembly holds every delivered state
        params%nstates = nstates
        l_capped = worker_nthr < 1 .and. params%mlx /= 'no'
        if( l_capped )then
            params%nthr = delivery_team(master_threads(params%ncpus))
            params%l_nthr_absent = .false.
            call plan_children(params, plan, box)
            params%nthr = nthr_master
            params%l_nthr_absent = l_absent
            ! auto on the CPU: insertion bounds it there, and it takes every lane
            l_capped = plan%on_gpu() .or. .not. plan%fits()
        endif
        if( .not. l_capped )then
            if( worker_nthr > 0 ) params%nthr = worker_nthr
            call plan_children(params, plan, box)
        endif
        params%nthr    = nthr_master
        params%nstates = nstates_run
        if( .not. plan%fits() )then
            why = 'flex_pca cannot plan the state maps: '//plan%why_not()
            THROW_HARD(why)
        endif
        call cline_rec%set('nparts',  plan%parts())
        call cline_rec%set('ncunits', plan%lanes())
        call cline_rec%set('nthr',    plan%lane_threads())
        if( .not. plan%on_gpu() ) call cline_rec%set('mlx', 'no')
        write(logfhandle,'(A)') '>>> FLEX_PCA DELIVERY '//plan%describe()
        call plan%kill
    end subroutine plan_delivery

    ! The team of a delivery lane on ncores cores: an even part for DELIVERY_NPARTS lanes, never fewer threads than a
    ! planned lane has
    pure integer function delivery_team( ncores )
        use simple_defs_resources, only: RES_LANE_MIN_NTHR
        integer, intent(in) :: ncores
        delivery_team = max(1, min(ncores, max(RES_LANE_MIN_NTHR, ncores / DELIVERY_NPARTS)))
    end function delivery_team

end module simple_flex_pca_project_gateway
