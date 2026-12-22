!@descr: collect matching particle rows, fit independent half solutions and publish a consensus project
module simple_ptcl_consensus_strategy
use, intrinsic :: iso_fortran_env,   only: int64
use simple_defs,                     only: dp, dpi, logfhandle
use simple_defs_consensus,           only: pose_observation, consensus_result, MAX_EXACT_STATES, POSE_ACCEPTED, COVERAGE_2D, &
    & consensus_problem, consensus_fit, angular_spread, comparison_report, POSE_RETAINED, SAMPLING_TOL, DEFAULT_CONSENSUS, &
    & angle_summary, orientation_comparison, CONSENSUS_REFERENCE_FNAME, CONSENSUS_AGREEMENT_FNAME, &
    & CONSENSUS_AGREEMENT_PTCLS_FNAME, COMPARE_SCORED, COMPARE_UNMEASURED, COMPARE_RELABELLED, COMPARE_REJECTED, &
    & COMPARE_OUTCOMES, REPORT_OUTLIER_DEG
use simple_rnd,                      only: ensure_run_seed, RND_KEYED_VERSION
use simple_string,                   only: string
use simple_timer,                    only: tic, toc, timer_int_kind
use simple_error,                    only: simple_exception
use simple_fileio,                   only: read_filetable, get_fpath
use simple_syslib,                   only: simple_file_stat, simple_atomic_replace, simple_abspath, simple_rmfile, &
    &file_exists, get_process_id
use simple_string_utils,             only: int2str
use simple_parameters,               only: parameters
use simple_builder,                  only: builder
use simple_cmdline,                  only: cmdline
use simple_sp_project,               only: sp_project
use simple_eo_partition,             only: eo_partition_status, EO_COMPLETE
use simple_oris,                     only: oris
use simple_ori_utils,                only: dm2euler
use simple_sym,                      only: sym, is_valid_pointgroup
use simple_ptcl_consensus,           only: label_mapping, vote_labels, fit_consensus, same_alignment, &
    &register_for_comparison, compare_projects, deviation_stats, read_pose, compare_orientations
use simple_ptcl_consensus_reference, only: write_consensus_reference, read_consensus_reference
use simple_ptcl_consensus_package,   only: check_package_request, write_consensus_package, publish_consensus_package
implicit none
public :: run_ptcl_consensus, run_ptcl_consensus_report
private
#include "simple_local_flags.inc"
character(len=*),  parameter :: CONSENSUS_REPORT = 'ptcl3D_state_consensus.txt', &
    & FRAME_REPORT = 'consensus_frames.csv', POSE_REPORT = 'consensus_particles.csv', &
    & PROJECT_REPORT = 'consensus_projects.csv', ANGLE_REPORT = 'consensus_angles.csv', &
    & RANK_REPORT = 'consensus_consistency.csv', CLASS_REPORT = 'consensus_classes.csv'
character(len=32), parameter :: REPORTS(*) = [character(len=32) :: CONSENSUS_REPORT, FRAME_REPORT, POSE_REPORT, &
    &PROJECT_REPORT, ANGLE_REPORT, RANK_REPORT, CLASS_REPORT, CONSENSUS_REFERENCE_FNAME]
character(len=*),  parameter :: SUMMARY_COLUMNS = 'n,mean_deg,median_deg,rms_deg,p95_deg,max_deg,n_gt_10_deg'

contains

    subroutine run_ptcl_consensus( cline )
        class(cmdline), intent(inout) :: cline
        type(parameters) :: params
        type(string)     :: point_group, table, dir
        type(string), allocatable :: fnames(:)
        integer       :: j
        type(builder) :: build
        logical       :: explicit_n
        if( .not.cline%defined('projtab') ) THROW_HARD('ptcl_consensus requires projtab')
        if( .not.cline%defined('mkdir') ) call cline%set('mkdir','yes')
        if( .not.cline%defined('prune') ) call cline%set('prune','no')
        if( .not.cline%defined('oritype') ) call cline%set('oritype','ptcl3D')
        if( .not.cline%defined('consensus') ) call cline%set('consensus',DEFAULT_CONSENSUS)
        if( cline%defined('dir_exec') .or. cline%defined('outdir') ) THROW_HARD('Use a fresh consensus directory')
        if( cline%get_carg('consensus') /= 'state' )then
            if( cline%get_carg('prune') /= 'no' ) THROW_HARD('prune requires state voting only')
            if( cline%get_carg('oritype') == 'ptcl3D' )then
                if( .not.cline%defined('pgrp') ) THROW_HARD('pgrp is required for 3D poses, including pgrp=c1 for no symmetry')
                point_group = cline%get_carg('pgrp')
                if( point_group=='' ) THROW_HARD('Empty point group')
                if( .not.is_valid_pointgroup(point_group%to_char()) ) THROW_HARD('Invalid point group')
            else
                if( cline%defined('pgrp') .or. cline%defined('nstates') ) THROW_HARD('pgrp and nstates require ptcl3D')
            endif
        endif
        ! Resolve the table before params%new discovers local projects or changes directory.
        table = simple_abspath(cline%get_carg('projtab'))
        dir = get_fpath(table)
        call read_filetable(table,fnames)
        if( .not.allocated(fnames) ) THROW_HARD('Empty project table')
        if( size(fnames)<1 ) THROW_HARD('Empty project table')
        do j=1,size(fnames)
            if( fnames(j)%strlen_trim()==0 ) THROW_HARD('Empty project path in projtab')
            if( fnames(j)%to_char([1,1]) /= '/' ) fnames(j) = dir//fnames(j)
            fnames(j) = simple_abspath(fnames(j))
        enddo
        if( .not.cline%defined('projfile') )then
            if( cline%get_carg('mkdir')=='no' ) THROW_HARD('mkdir=no requires a separate target projfile outside projtab')
            call cline%set('projfile',fnames(1))
        endif
        call check_package_request(cline)
        explicit_n = cline%defined('nstates')
        call params%new(cline)
        call consensus_exec(params,build,explicit_n,fnames)
    end subroutine run_ptcl_consensus

    subroutine consensus_exec( params, build, explicit_n, fnames )
        class(parameters),      intent(inout) :: params
        class(builder), target, intent(inout) :: build
        logical,                intent(in)    :: explicit_n
        type(string),           intent(in)    :: fnames(:)
        type(sp_project),       pointer     :: target_proj
        class(oris),            pointer     :: field
        type(string),           allocatable :: cavgs(:),run_ids(:)
        character(len=:),       allocatable :: pending
        type(pose_observation), allocatable :: obs(:,:)
        type(consensus_result), allocatable :: solutions(:)
        type(sym) :: group
        integer, allocatable :: original_states(:),consensus_states(:),source_labels(:,:),mapped_labels(:,:),state_maps(:,:)
        integer, allocatable :: votes(:,:),eo(:),indices(:),reference(:)
        logical, allocatable :: tied(:),badclass(:)
        logical                 :: planar,poses,voting
        integer                 :: nstates,nptcls,nprojs,iproj,iptcl,label,unit_frames,unit_poses,i,s
        character(len=512)      :: msg
        integer(timer_int_kind) :: started
        integer(int64)          :: seed
        integer                 :: unit_classes
        real(dp)                :: fit_time
        planar = params%oritype == 'ptcl2D'
        poses = params%consensus /= 'state'
        voting = params%consensus /= 'pose'
        if( .not.planar .and. params%oritype /= 'ptcl3D' ) THROW_HARD('Expected ptcl2D or ptcl3D')
        if( .not.poses .and. planar ) THROW_HARD('State voting requires ptcl3D')
        if( poses .and. voting .and. params%consensus /= 'joint' ) THROW_HARD('Expected state, pose or joint')
        started = tic()
        fit_time = 0
        nprojs = size(fnames)
        if( nprojs < merge(2,1,poses) ) THROW_HARD('Insufficient projects for consensus')
        pending = '.pending.'//int2str(get_process_id())
        call check_paths
        target_proj => build%spproj
        call target_proj%read(params%projfile)
        call target_proj%ptr2oritype(trim(params%oritype),field)
        nptcls = field%get_noris()
        if( nptcls < 1 ) THROW_HARD('Empty target particle field')
        indices = [(i,i=1,nptcls)]
        original_states = field%get_all_asint('state')
        eo = field%get_all_asint('eo')
        call check_rows(target_proj,field)
        if( poses .and. target_proj%os_ptcl2D%get_noris()==nptcls .and. target_proj%os_ptcl3D%get_noris()==nptcls )then
            if( any((target_proj%os_ptcl2D%get_all_asint('state')>0) .neqv. &
                &(target_proj%os_ptcl3D%get_all_asint('state')>0)) ) THROW_HARD('Conflicting target particle selections')
        endif
        allocate(cavgs(nprojs),run_ids(nprojs))
        allocate(source_labels(nprojs,nptcls),mapped_labels(nprojs,nptcls),source=0)
        if( poses ) allocate(obs(nprojs,nptcls),solutions(nptcls))
        do iproj=1,nprojs
            call read_source(iproj)
        enddo
        write(logfhandle,'(a,f10.4)') '>>> CONSENSUS INPUT AND PACKING (s) ',toc(started)
        reference = source_labels(1,:)
        if( .not.voting )then
            reference = original_states
            if( planar ) reference = field%get_all_asint('class')
            where( original_states <= 0 ) reference = 0
        endif
        nstates = max(maxval(reference),maxval(source_labels))
        if( explicit_n )then
            if( params%nstates < nstates ) THROW_HARD('Positive label exceeds nstates')
            nstates = params%nstates
        else if( poses .and. .not.planar )then
            do i=0,1
                if( maxval(source_labels,mask=spread(eo==i,1,nprojs)) /= nstates )then
                    THROW_HARD('Inconsistent state bounds. Specify nstates')
                endif
            enddo
            write(logfhandle,'(a,i0)') '>>> INFERRED STATES ',nstates
        endif
        if( nstates < 1 ) THROW_HARD('No positive labels')
        if( .not.planar .and. nstates > MAX_EXACT_STATES ) THROW_HARD('Exact matching supports up to eight states')
        if( planar .and. nstates > nptcls ) THROW_HARD('Invalid class range')
        if( .not.poses ) write(logfhandle,'(a)') '>>> STATE ONLY. MATCHING LABELS ON THE FULL TABLE'
        allocate(badclass(nstates),source=.false.)
        call resolve_labels
        if( poses .and. .not.planar )then
            do iproj=2,nprojs
                do i=1,iproj-1
                    if( .not.same_alignment(obs,mapped_labels,i,iproj) ) cycle
                    write(logfhandle,'(a,i0,a,i0)') '>>> IDENTICAL PTCL3D ALIGNMENTS IN PROJECTS ',i,' AND ',iproj
                    THROW_HARD('Repeated ptcl3D solution. List each independent 3D alignment only once')
                enddo
            enddo
            do s=1,nstates
                do i=0,1
                    if( .not.any(consensus_states==s .and. eo==i) ) THROW_HARD('Missing required state in half')
                enddo
            enddo
        endif
        if( poses )then
            seed = ensure_run_seed()
            call target_proj%set_rnd_seed(seed,RND_KEYED_VERSION)
            if( planar )then
                open(newunit=unit_classes,file=CLASS_REPORT//pending,status='new',action='write')
                write(unit_classes,'(a)') 'class,particles,reason'
                call group%new('c1')
            else
                call group%new(trim(params%pgrp))
            endif
            open(newunit=unit_frames,file=FRAME_REPORT//pending,status='new',action='write')
            write(unit_frames,'(a)') 'half,label,project,raw,hand,shared,direct_rad,mirror_rad,sweeps,rank,q11,q21,q31,q12,q22,q32,q13,q23,q33,t1,t2,t3,changed_sets'
            do s=1,nstates
                if( .not.any(consensus_states == s) ) cycle
                call solve_group(s)
            enddo
            close(unit_frames)
            if( planar ) close(unit_classes)
            write(logfhandle,'(a,f10.4)') '>>> CONSENSUS FIT (s) ',fit_time
            if( .not.planar ) call report_agreement
            call save_poses
            call group%kill
            if( params%package_dir%strlen_trim() > 0 ) call write_consensus_package(params, target_proj, &
                &consensus_states, solutions%status==POSE_ACCEPTED, nprojs, pending)
        endif
        call publish
        if( params%package_dir%strlen_trim() > 0 ) call publish_consensus_package(params, pending)
        call target_proj%kill
    contains

        subroutine check_paths
            integer(int64), parameter   :: TYPE_MASK = int(o'170000',int64), REGULAR = int(o'100000',int64)
            integer,        parameter   :: ENOENT = 2
            integer(int64), allocatable :: buf(:),ids(:,:)
            integer :: j,k,stat
            allocate(ids(2,-1:nprojs))
            call simple_file_stat(params%projtab,stat,buf)
            if( stat /= 0 ) THROW_HARD('Cannot stat project table')
            ids(:,-1) = buf(:2)
            call simple_file_stat(params%projfile,stat,buf)
            if( stat /= 0 ) THROW_HARD('Cannot stat target project')
            ids(:,0) = buf(:2)
            do j=1,nprojs
                call simple_file_stat(fnames(j),stat,buf)
                if( stat /= 0 ) THROW_HARD('Cannot stat '//fnames(j)%to_char())
                ids(:,j) = buf(:2)
                do k=0,j-1
                    if( all(ids(:,j)==ids(:,k)) ) THROW_HARD('Duplicate project or source aliases output')
                enddo
            enddo
            ! An in-place run also retires the reports of the preceding mode.
            do j=1,size(REPORTS)
                call simple_file_stat(trim(REPORTS(j)),stat,buf)
                if( stat==ENOENT ) cycle
                if( stat/=0 .or. iand(buf(3),TYPE_MASK)/=REGULAR ) THROW_HARD('Invalid report destination '//trim(REPORTS(j)))
                do k=-1,nprojs
                    if( all(buf(:2)==ids(:,k)) ) THROW_HARD('Report aliases a project or table '//trim(REPORTS(j)))
                enddo
                if( file_exists(trim(REPORTS(j))//pending//'.old') ) THROW_HARD('Existing report backup '//trim(REPORTS(j)))
            enddo
        end subroutine check_paths

        subroutine check_rows( project, os )
            class(sp_project), intent(inout) :: project
            class(oris),       intent(in)    :: os
            logical, allocatable :: seen(:)
            integer, allocatable :: start(:)
            integer :: k,l,row,n
            if( os%get_noris() /= nptcls ) THROW_HARD('Particle count mismatch')
            if( poses )then
                if( eo_partition_status(project,msg) /= EO_COMPLETE ) THROW_HARD(trim(msg))
            endif
            n = project%os_stk%get_noris()
            if( n<1 ) THROW_HARD('No particle stacks')
            allocate(start(0:n))
            start(0) = 0
            do k=1,n
                start(k) = start(k-1)+project%os_stk%get_int(k,'nptcls_stk')
            enddo
            allocate(seen(start(n)),source=.false.)
            do row=1,nptcls
                if( poses .and. os%get_state(row)>0 .and. original_states(row)>0 )then
                    if( os%get_int(row,'eo')/=eo(row) .or. eo(row)<0 .or. eo(row)>1 )then
                        THROW_HARD('Missing or conflicting active particle half')
                    endif
                endif
                call project%map_ptcl_ind2stk_ind(trim(params%oritype),row,k,l)
                if( k<1 .or. k>n ) THROW_HARD('Invalid stack index')
                if( l<1 .or. l>start(k)-start(k-1) ) THROW_HARD('Invalid particle index')
                l = start(k-1)+l
                if( seen(l) ) THROW_HARD('Duplicate particle row')
                seen(l) = .true.
            enddo
        end subroutine check_rows

        subroutine read_source( j )
            integer, intent(in) :: j
            type(sp_project), target  :: source
            class(oris),      pointer :: os
            integer :: row,k,ncls
            real    :: smpd
            logical :: partial
            call source%read(fnames(j))
            run_ids(j) = ''
            if( poses .and. .not.planar .and. source%projinfo%get_noris()>0 )then
                if( source%projinfo%isthere(1,'solve3D_run_id') )then
                    call source%projinfo%getter(1,'solve3D_run_id',run_ids(j))
                endif
                if( run_ids(j)/='' )then
                    do k=1,j-1
                        if( run_ids(k)/=run_ids(j) ) cycle
                        write(logfhandle,'(a,i0,a,i0,2a)') '>>> PROJECTS ',k,' AND ',j,' SHARE SOLVE3D RUN ID ',run_ids(j)%to_char()
                        exit
                    enddo
                endif
            endif
            call source%ptr2oritype(trim(params%oritype),os)
            call check_rows(source,os)
            if( .not.target_proj%ptcl_rows_match(source,trim(params%oritype),indices,msg) ) THROW_HARD(trim(msg))
            if( source%get_box() /= target_proj%get_box() ) THROW_HARD('Box mismatch')
            if( abs(source%get_smpd()-target_proj%get_smpd()) > SAMPLING_TOL ) THROW_HARD('Sampling mismatch')
            call source%get_cavgs_stk(cavgs(j),ncls,smpd,fail=.false.)
            if( ncls>0 )then
                do k=1,j-1
                    if( cavgs(k)/=cavgs(j) ) cycle
                    write(logfhandle,'(a,i0,a,i0,a,a)') '>>> PROJECTS ',k,' AND ',j,' SHARE CLASS AVERAGES ',cavgs(j)%to_char()
                    exit
                enddo
            endif
            partial = .false.
            if( poses )then
                partial = any(os%get_all_asint('updatecnt') > 0)
                if( .not.partial ) write(logfhandle,'(a,i0,a)') '>>> PROJECT ',j, &
                    &' HAS NO UPDATE HISTORY. OMITTING UNCONFIRMED ZERO POSES'
            endif
            do row=1,nptcls
                if( original_states(row) <= 0 .or. os%get_state(row) <= 0 ) cycle
                source_labels(j,row) = os%get_state(row)
                if( planar ) source_labels(j,row) = os%get_int(row,'class')
                if( source_labels(j,row) < 0 ) THROW_HARD('Negative class')
                if( .not.poses .or. source_labels(j,row) == 0 ) cycle
                call read_pose(os,row,partial,planar,obs(j,row))
            enddo
            if( planar )then
                do k=1,j-1
                    if( .not.same_alignment(obs,source_labels,k,j) ) cycle
                    write(logfhandle,'(a,i0,a,i0)') '>>> IDENTICAL PTCL2D ALIGNMENTS IN PROJECTS ',k,' AND ',j
                    THROW_HARD('Repeated ptcl2D solution. List each independent 2D alignment only once')
                enddo
            endif
            call source%kill
        end subroutine read_source

        subroutine resolve_labels
            integer, allocatable :: counts(:,:),map(:),tally(:)
            integer :: row,j,k,h,l
            logical :: ok
            allocate(state_maps(nprojs,nstates),counts(nstates,nstates),map(nstates),tally(nstates))
            allocate(consensus_states(nptcls),source=0)
            allocate(tied(nptcls),source=.false.)
            if( voting .and. .not.planar ) allocate(votes(nstates,nptcls))
            do j=1,nprojs
                do h=0,merge(1,0,poses)
                    counts = 0
                    do row=1,nptcls
                        if( poses .and. eo(row) /= h ) cycle
                        k = source_labels(j,row)
                        l = reference(row)
                        if( k>0 .and. l>0 ) counts(k,l) = counts(k,l)+1
                    enddo
                    if( j==1 .and. voting )then
                        map = [(k,k=1,nstates)]
                    else
                        call label_mapping(counts,planar,map,ok,legacy=.not.poses)
                        if( .not.ok )then
                            if( poses ) THROW_HARD('Ambiguous label correspondence')
                            write(logfhandle,'(a,i0,a,*(1x,i0))') '>>> WARNING: Ambiguous pooled label match for project ', &
                                &j,', using the first best permutation',map
                        endif
                        if( poses .and. .not.planar )then
                            do row=1,nptcls
                                k = source_labels(j,row)
                                if( k==0 .or. eo(row)/=h ) cycle
                                if( map(k)==0 ) THROW_HARD('No direct overlap for occupied state')
                            enddo
                        endif
                    endif
                    if( h==0 )then
                        state_maps(j,:) = map
                    else if( planar )then
                        do k=1,nstates
                            l = state_maps(j,k)
                            if( l==map(k) ) cycle
                            if( l>0 .and. map(k)>0 ) THROW_HARD('Halves disagree on class mapping')
                            badclass(max(l,map(k))) = .true.
                            map(k) = 0
                            state_maps(j,k) = 0
                        enddo
                    else if( any(map/=state_maps(j,:)) )then
                        THROW_HARD('Halves disagree on label mapping')
                    endif
                enddo
                do row=1,nptcls
                    k = source_labels(j,row)
                    if( k>0 ) mapped_labels(j,row) = map(k)
                enddo
            enddo
            if( voting )then
                do row=1,nptcls
                    call vote_labels(mapped_labels(:,row),tally,consensus_states(row),tied(row))
                    if( .not.planar ) votes(:,row) = tally
                enddo
            else
                consensus_states = reference
            endif
            write(logfhandle,'(a,i0)') '>>> PARTICLES WITH POSITIVE LABELS ', count(consensus_states>0)
        end subroutine resolve_labels

        subroutine solve_group( state )
            integer, intent(in) :: state
            type(consensus_problem) :: data(0:1)
            type(consensus_fit)     :: fit(0:1)
            integer, allocatable :: lookup(:,:)
            real(dp) :: t(3)
            integer  :: j,k,h,f,n,nf,row,raw
            if( badclass(state) )then
                call failed_group(state,'Missing or unresolved half mapping')
                return
            endif
            allocate(lookup(nprojs,nstates),source=0)
            nf = 0
            do j=1,nprojs
                do k=1,nstates
                    if( state_maps(j,k)==0 ) cycle
                    if( state_maps(j,k)/=state ) cycle
                    if( .not.any(source_labels(j,:)==k) ) cycle
                    nf = nf+1
                    lookup(j,k) = nf
                enddo
            enddo
            if( count(lookup(1,:)>0)/=1 )then
                call failed_group(state,'Need one reference frame in project 1')
                return
            endif
            if( nf<2 .or. all(lookup(1,:)==0) )then
                call failed_group(state,'Missing direct anchor or second frame')
                return
            endif
            do h=0,1
                associate( d=>data(h), r=>fit(h) )
                    allocate(r%frames(nf))
                    do j=1,nprojs
                        do k=1,nstates
                            f = lookup(j,k)
                            if( f==0 ) cycle
                            r%frames(f)%project = j
                            r%frames(f)%raw = k
                        enddo
                    enddo
                    d%rows = pack(indices,eo==h .and. consensus_states==state)
                    n = size(d%rows)
                    if( n==0 )then
                        call failed_group(state,'Missing half in required group')
                        return
                    endif
                    allocate(d%obs(nprojs,n))
                    d%seed = seed
                    d%half = h
                    d%planar = planar
                    d%tied = tied(d%rows)
                    do k=1,n
                        row = d%rows(k)
                        do j=1,nprojs
                            if( mapped_labels(j,row)/=consensus_states(row) ) cycle
                            raw = source_labels(j,row)
                            d%obs(j,k) = obs(j,row)
                            d%obs(j,k)%frame = lookup(j,raw)
                        enddo
                    enddo
                    started = tic()
                    call fit_consensus(d,group,r,msg)
                    fit_time = fit_time+toc(started)
                    if( len_trim(msg)>0 )then
                        write(logfhandle,'(a,i0,a,i0)') '>>> LABEL ',state,' HALF ',h
                        call failed_group(state,trim(msg))
                        return
                    endif
                    if( .not.planar ) call register_for_comparison(obs,d%rows,d%obs,r%frames)
                    deallocate(d%obs)
                end associate
            enddo
            if( any(fit(0)%frames%hand/=fit(1)%frames%hand) ) THROW_HARD('Halves disagree on relative hand')
            do h=0,1
                associate( d=>data(h), r=>fit(h) )
                    solutions(d%rows) = r%poses
                    do f=1,nf
                        t = 0
                        t(:size(r%origins%offsets,1)) = r%origins%offsets(:,f)
                        associate( fr=>r%frames(f) )
                            write(unit_frames,'(*(g0,:,","))') h,state,fr%project,fr%raw,fr%hand,fr%common, &
                                &fr%score,r%sweeps,r%origins%rank,fr%q,t,r%changed
                        end associate
                    enddo
                end associate
            enddo
        end subroutine solve_group

        subroutine failed_group( state, reason )
            integer,          intent(in) :: state
            character(len=*), intent(in) :: reason
            if( .not.planar ) THROW_HARD(reason)
            where( consensus_states==state ) solutions%status = POSE_RETAINED
            write(unit_classes,'(i0,",",i0,",",a)') state,count(consensus_states==state),'"'//trim(reason)//'"'
            write(logfhandle,'(a,i0,2a)') '>>> RETAINING TARGET POSES IN CLASS ',state,' ',trim(reason)
        end subroutine failed_group

        subroutine report_consistency( spreads, order )
            type(angular_spread), intent(in) :: spreads(:)
            integer,              intent(in) :: order(:)
            integer :: u,k,row,n,high,low
            n = count(spreads%npairs>0)
            open(newunit=u,file=RANK_REPORT//pending,status='new',action='write')
            write(u,'(a)') 'rank_difficult,rank_consistent,particle,stkind,indstk,half,label,status,n_poses,n_pairs,'// &
                &'mean_pair_deg,rms_pair_deg,max_pair_deg,project_a,project_b'
            do k=1,size(order)
                row = order(k)
                high = 0
                low = 0
                if( k<=n )then
                    high = k
                    low = n+1-k
                endif
                associate( d=>spreads(row) )
                    write(u,'(*(g0,:,","))') high,low,row,field%get_int(row,'stkind'),field%get_int(row,'indstk'), &
                        &eo(row),consensus_states(row),solutions(row)%status,d%nposes,d%npairs,d%mean,d%rms,d%maximum,d%worst
                end associate
            enddo
            close(u)
            if( n==0 ) return
            write(logfhandle,'(a,i0,a,i0)') '>>> PARTICLE CONSISTENCY RANKED ',n,' UNRANKED ',size(order)-n
            write(logfhandle,'(a,i0,a,f10.5)') '>>> LEAST CONSISTENT PARTICLE ',order(1),' PAIR RMS (deg) ',spreads(order(1))%rms
            write(logfhandle,'(a,i0,a,f10.5)') '>>> MOST CONSISTENT PARTICLE ',order(n),' PAIR RMS (deg) ',spreads(order(n))%rms
        end subroutine report_consistency

        subroutine report_agreement
            character(len=*), parameter :: COLUMNS = 'consensus_n,consensus_mean_deg,consensus_median_deg,'// &
                &'consensus_rms_deg,consensus_p95_deg,consensus_max_deg,consensus_n_gt_10_deg'
            type(string)            :: name
            integer                 :: u,j,row
            type(comparison_report) :: report
            call compare_projects(obs,solutions,consensus_states,group,report)
            call report_consistency(report%spreads,report%order)
            associate( medoid=>report%medoid,ncommon=>report%ncommon,scores=>report%scores, &
                &fitted=>report%fitted,angles=>report%angles )
            if( medoid>0 )then
                write(logfhandle,'(a,i0,2a)') '>>> MEDOID PROJECT ',medoid,' ',fnames(medoid)%to_char()
                write(logfhandle,'(a,i0,a,f10.5)') '>>> COMMON PARTICLES ',ncommon,' MEAN ANGLE TO OTHER PROJECTS (deg) ',scores(medoid)
            else
                write(logfhandle,'(a)') '>>> MEDOID UNAVAILABLE. NO ACCEPTED PARTICLE HAS MATCHING POSES IN EVERY PROJECT'
            endif
            open(newunit=u,file=ANGLE_REPORT//pending,status='new',action='write')
            write(u,'(a)',advance='no') 'particle,half,label,status,'//COLUMNS
            do j=1,nprojs
                write(u,'(a,i0,a)',advance='no') ',consensus_project_',j,'_deg'
            enddo
            write(u,'(a)',advance='no') ',medoid_project'
            do j=1,nprojs
                write(u,'(a,i0,a)',advance='no') ',medoid_project_',j,'_deg'
            enddo
            write(u,*)
            do row=1,nptcls
                if( consensus_states(row)<=0 ) cycle
                write(u,'(4(i0,","))',advance='no') row,eo(row),consensus_states(row),solutions(row)%status
                call write_angle_summary(u,pack(fitted(:,row),fitted(:,row)>=0),.false.)
                call write_angle_columns(u,fitted(:,row))
                write(u,'(a,i0)',advance='no') ',',medoid
                call write_angle_columns(u,angles(:,row))
                write(u,*)
            enddo
            close(u)
            open(newunit=u,file=PROJECT_REPORT//pending,status='new',action='write')
            write(u,'(a)') 'project,'//COLUMNS//',medoid_project,common_n,mean_to_other_projects_deg,path'
            do j=1,nprojs
                name = fnames(j)
                call name%substr_replace('"','""')
                write(u,'(i0,a)',advance='no') j,','
                call write_angle_summary(u,pack(fitted(j,:),fitted(j,:)>=0),.false.)
                write(u,'(2(",",i0))',advance='no') medoid,ncommon
                call write_angle_columns(u,scores(j:j))
                write(u,'(a)') ',"'//name%to_char()//'"'
            enddo
            write(u,'(a)',advance='no') '0,'
            call write_angle_summary(u,pack(fitted,fitted>=0),.true.)
            write(u,'(2(",",i0),a)') medoid,ncommon,',,ALL'
            close(u)
            end associate
        end subroutine report_agreement

        subroutine save_poses
            logical, allocatable :: accepted(:)
            integer :: row
            accepted = solutions%status == POSE_ACCEPTED
            if( .not.any(accepted) ) THROW_HARD('No reliable particle consensus')
            open(newunit=unit_poses,file=POSE_REPORT//pending,status='new',action='write')
            write(unit_poses,'(a)') 'particle,half,label,status,source,support,max_deg,max_px,shift_se_px,e1,e2,e3,x,y'
            do row=1,nptcls
                if( original_states(row)<=0 ) cycle
                if( consensus_states(row)<=0 ) cycle
                associate( p=>solutions(row) )
                    if( p%status/=POSE_RETAINED )then
                        if( planar )then
                            call field%e3set(row,real(modulo(atan2(p%r(1,2),p%r(1,1))*180/dpi,360._dp)))
                        else
                            call field%set_euler(row,real(dm2euler(p%r)))
                        endif
                        call field%set_shift(row,real(p%xy))
                    endif
                    write(unit_poses,'(*(g0,:,","))') row,eo(row),consensus_states(row),p%status,p%source,p%support, &
                        &p%angle,p%spread,p%se,field%get_euler(row),field%get_2Dshift(row)
                end associate
            enddo
            close(unit_poses)
            call field%clean_entry('sampled')
            call field%set_updatecnt(1,pack(indices,accepted))
            call field%delete_entry('proj')
            call field%delete_entry('inpl')
            call field%delete_entry('corr')
            call field%delete_entry('corr_cart')
            call field%delete_entry('dist')
            call field%delete_entry('dist_inpl')
            call field%delete_entry('xincr')
            call field%delete_entry('yincr')
            call field%delete_entry('shincarg')
            call field%delete_entry('shincr')
            call field%delete_entry('shsig')
            call field%delete_entry('pconf')
            call field%delete_entry('pose_cont_status')
            write(logfhandle,'(a,i0,a,i0)') '>>> ACCEPTED ',count(accepted),' FALLBACK ', &
                &count(merge(original_states,consensus_states,planar)>0)-count(accepted)
        end subroutine save_poses

        subroutine publish
            integer :: k
            integer, allocatable :: cnt(:)
            if( planar )then
                if( voting ) call field%set_all('class',consensus_states)
                call target_proj%projinfo%set(1,COVERAGE_2D,1)
                do k=target_proj%os_out%get_noris(),1,-1
                    if( .not.target_proj%os_out%isthere(k,'imgkind') ) cycle
                    associate( kind=>target_proj%os_out%get_str(k,'imgkind') )
                        if( kind=='cavg' .or. kind=='frc2D' ) call target_proj%os_out%delete(k)
                    end associate
                enddo
                call target_proj%projinfo%delete_entry(1,'sigma2_state')
                call target_proj%os_cls2D%kill
                call target_proj%os_cls3D%kill
            else
                if( voting )then
                    cnt = field%get_all_asint('updatecnt')
                    if( any(original_states>0 .and. cnt>0) .and. any(consensus_states>0) )then
                        if( .not.any(consensus_states>0 .and. cnt>0) ) THROW_HARD('Selection loses all reconstruction coverage')
                    endif
                    call field%set_all('state',consensus_states)
                    if( target_proj%os_ptcl2D%get_noris()==nptcls ) call target_proj%os_ptcl2D%set_all('state',consensus_states)
                    call write_consensus_report
                endif
                if( poses .or. any(original_states/=consensus_states) .or. params%prune=='yes' )then
                    do k=1,target_proj%os_out%get_n('state')
                        call target_proj%remove_state_artifacts_from_osout(k)
                    enddo
                    call target_proj%remove_state_weights_from_osout()
                    call target_proj%projinfo%delete_entry(1,'solve3D_manifest')
                    call target_proj%projinfo%delete_entry(1,'solve3D_run_id')
                    call target_proj%projinfo%delete_entry(1,'sigma2_state')
                endif
                if( poses ) call write_consensus_reference(CONSENSUS_REFERENCE_FNAME//pending,target_proj,field, &
                    &consensus_states,solutions%status==POSE_ACCEPTED,params%pgrp,params%consensus,nprojs)
            endif
            if( params%prune=='yes' ) call target_proj%prune_particles
            call publish_files()
        end subroutine publish

        ! Keep the prior report set until the final project replacement succeeds.
        ! All renames are within the destination directory, even for an external target.
        subroutine publish_files()
            type(string) :: staged
            character(len=:), allocatable :: name,failed
            logical :: requested(size(REPORTS)),saved(size(REPORTS)),installed(size(REPORTS)),angles
            integer :: j,stat
            angles = poses .and. .not.planar
            requested = [voting .and. .not.planar, poses, poses, angles, angles, angles, planar, angles]
            saved = .false.
            installed = .false.
            stat = 0
            staged = params%projfile//pending//'.simple'
            if( file_exists(staged) ) THROW_HARD('Existing staged project '//staged%to_char())
            call target_proj%write(staged)
            do j=1,size(REPORTS)
                name = trim(REPORTS(j))
                if( file_exists(name) )then
                    call simple_atomic_replace(name,name//pending//'.old',stat)
                    if( stat/=0 ) exit
                    saved(j) = .true.
                endif
                if( .not.requested(j) ) cycle
                call simple_atomic_replace(name//pending,name,stat)
                if( stat/=0 ) exit
                installed(j) = .true.
            enddo
            if( j>size(REPORTS) )then
                name = params%projfile%to_char()
                call simple_atomic_replace(staged,params%projfile,stat)
            endif
            if( stat/=0 )then
                failed = name
                do j=1,size(REPORTS)
                    name = trim(REPORTS(j))
                    if( saved(j) )then
                        call simple_atomic_replace(name//pending//'.old',name,stat)
                        if( stat/=0 ) write(logfhandle,'(2a)') '>>> RESTORE REPORT FROM ',name//pending//'.old'
                    else if( installed(j) )then
                        call simple_rmfile(name)
                    endif
                    if( requested(j) .and. .not.installed(j) ) call simple_rmfile(name//pending)
                enddo
                call simple_rmfile(staged)
                THROW_HARD('Failed to publish '//failed)
            endif
            do j=1,size(REPORTS)
                if( saved(j) ) call simple_rmfile(trim(REPORTS(j))//pending//'.old')
            enddo
            if( voting .and. .not.planar ) write(logfhandle,'(A,A)') '>>> WROTE ', CONSENSUS_REPORT
        end subroutine publish_files

        subroutine write_consensus_report
            integer :: funit
            open(newunit=funit, file=CONSENSUS_REPORT//pending, status='new', action='write')
            write(funit,'(A)') '# ptcl3D_state_consensus report'
            write(funit,'(A,A)') '# target_projfile=', params%projfile%to_char()
            write(funit,'(A,A)') '# projtab=', params%projtab%to_char()
            write(funit,'(A,I0)') '# nprojects=', nprojs
            write(funit,'(A,I0)') '# nstates=', nstates
            do iproj = 1,nprojs
                write(funit,'(A,I0,A,A)') '# project_', iproj, '=', fnames(iproj)%to_char()
                write(funit,'(A,I0,A)', advance='no') '# state_map_project_', iproj, '_raw_to_consensus='
                do label = 1,nstates
                    if( label > 1 ) write(funit,'(A)', advance='no') ','
                    write(funit,'(I0)', advance='no') state_maps(iproj,label)
                enddo
                write(funit,*)
            enddo
            write(funit,'(A)', advance='no') 'particle,original_state,consensus_state'
            do label = 1,nstates
                write(funit,'(A,I0)', advance='no') ',votes_state_', label
            enddo
            do iproj = 1,nprojs
                write(funit,'(A,I0)', advance='no') ',project_raw_', iproj
            enddo
            do iproj = 1,nprojs
                write(funit,'(A,I0)', advance='no') ',project_mapped_', iproj
            enddo
            write(funit,*)
            do iptcl = 1,nptcls
                write(funit,'(I0,A,I0,A,I0)', advance='no') &
                    iptcl, ',', original_states(iptcl), ',', consensus_states(iptcl)
                do label = 1,nstates
                    write(funit,'(A,I0)', advance='no') ',', votes(label,iptcl)
                enddo
                do iproj = 1,nprojs
                    write(funit,'(A,I0)', advance='no') ',', source_labels(iproj,iptcl)
                enddo
                do iproj = 1,nprojs
                    write(funit,'(A,I0)', advance='no') ',', mapped_labels(iproj,iptcl)
                enddo
                write(funit,*)
            enddo
            close(funit)
        end subroutine write_consensus_report

    end subroutine consensus_exec

    ! Score a project's ptcl3D poses against the consensus reference of the same images. The name holds 'report',
    ! so simple_exec appends no job description: the scored project stays unchanged.
    subroutine run_ptcl_consensus_report( cline )
        class(cmdline), intent(inout) :: cline
        type(parameters) :: params
        type(builder)    :: build
        if( .not.cline%defined('projfile') ) THROW_HARD('ptcl_consensus_report requires projfile, the project to score')
        if( .not.cline%defined('infile') ) THROW_HARD('ptcl_consensus_report requires infile, a consensus reference')
        if( .not.cline%defined('mkdir') ) call cline%set('mkdir','yes')
        call params%new(cline)
        call consensus_report_exec(params,build)
    end subroutine run_ptcl_consensus_report

    subroutine consensus_report_exec( params, build )
        class(parameters),      intent(inout) :: params
        class(builder), target, intent(inout) :: build
        character(len=*), parameter :: HANDS(0:1) = [character(len=8) :: 'direct','mirrored']
        type(oris)                   :: reference
        type(orientation_comparison) :: result
        type(sym)                    :: group
        character(len=512)           :: msg
        character(len=32)            :: pgrp
        integer, allocatable :: states(:),raw(:),eo(:),mapped(:)
        integer :: s,ns,u,row,k
        call build%spproj%read(params%projfile)
        call read_consensus_reference(params%infile,build%spproj,reference,pgrp,msg)
        if( len_trim(msg)>0 ) THROW_HARD(trim(msg))
        if( .not.is_valid_pointgroup(trim(pgrp)) ) THROW_HARD('Invalid point group in the consensus reference')
        call group%new(trim(pgrp))
        call compare_orientations(reference,build%spproj%os_ptcl3D,group,result,msg)
        if( len_trim(msg)>0 ) THROW_HARD(trim(msg))
        states = reference%get_all_asint('state')
        eo     = reference%get_all_asint('eo')
        raw    = build%spproj%os_ptcl3D%get_all_asint('state')
        allocate(mapped(size(raw)),source=0)
        do row=1,size(raw)
            if( raw(row)>0 ) mapped(row) = result%state_map(raw(row))
        enddo
        ns = size(result%state_map)
        write(logfhandle,'(4a)') '>>> CONSENSUS REFERENCE ',params%infile%to_char(),' POINT GROUP ',trim(pgrp)
        open(newunit=u,file=CONSENSUS_AGREEMENT_FNAME,status='replace',action='write')
        write(u,'(a)') 'state,candidate_state,hand,reference_n,unmeasured_n,relabelled_n,rejected_n,'// &
            &'within_10_deg_n,within_10_deg_fraction,'//SUMMARY_COLUMNS
        do s=1,ns
            if( .not.any(result%outcome>0 .and. states==s) ) cycle
            k = findloc(result%state_map,s,dim=1)
            write(logfhandle,'(a,i0,a,i0,2a)') '>>> STATE ',s,' CANDIDATE STATE ',k,' HAND ',trim(HANDS(result%frames(0,s)%hand))
            write(u,'(2(i0,","),i0,",")',advance='no') s,k,result%frames(0,s)%hand
            call write_agreement(states==s,.false.)
        enddo
        write(u,'(a)',advance='no') '0,,,'
        call write_agreement(states>0,.true.)
        close(u)
        open(newunit=u,file=CONSENSUS_AGREEMENT_PTCLS_FNAME,status='replace',action='write')
        write(u,'(a)') 'particle,half,state,candidate_state,outcome,angle_deg'
        do row=1,size(states)
            if( result%outcome(row)<=0 ) cycle
            write(u,'(4(i0,","),a)',advance='no') row,eo(row),states(row),mapped(row),trim(COMPARE_OUTCOMES(result%outcome(row)))
            call write_angle_columns(u,result%angles(row:row))
            write(u,*)
        enddo
        close(u)
        write(logfhandle,'(4a)') '>>> WROTE ',CONSENSUS_AGREEMENT_FNAME,' AND ',CONSENSUS_AGREEMENT_PTCLS_FNAME
        call group%kill
        call reference%kill
        call build%spproj%kill
    contains

        ! Coverage counts each reference pose once. Angles come from the scored rows only.
        subroutine write_agreement( selected, pooled )
            logical, intent(in) :: selected(:)
            logical, intent(in) :: pooled
            integer :: counts(4),nref,within,outcome
            do outcome=1,4
                counts(outcome) = count(selected .and. result%outcome==outcome)
            enddo
            nref   = sum(counts)
            within = count(selected .and. result%outcome==COMPARE_SCORED .and. result%angles<=REPORT_OUTLIER_DEG)
            write(u,'(5(i0,","),g0,",")',advance='no') nref,counts(COMPARE_UNMEASURED),counts(COMPARE_RELABELLED), &
                &counts(COMPARE_REJECTED),within,real(within,dp)/max(1,nref)
            call write_angle_summary(u,pack(result%angles,selected .and. result%outcome==COMPARE_SCORED),.false.)
            write(u,*)
            if( .not.pooled ) return
            write(logfhandle,'(4(a,i0))') '>>> SCORED ',counts(COMPARE_SCORED),' UNMEASURED ',counts(COMPARE_UNMEASURED), &
                &' RELABELLED ',counts(COMPARE_RELABELLED),' REJECTED ',counts(COMPARE_REJECTED)
            write(logfhandle,'(a,i0,a,i0,a,f8.5)') '>>> WITHIN 10 DEG ',within,' OF ',nref,' REFERENCE POSES, FRACTION ', &
                &real(within,dp)/max(1,nref)
            associate( stats=>result%summary )
                if( stats%n>0 ) write(logfhandle,'(a,i0,a,5f10.5)') '>>> ANGLES TO CONSENSUS (deg) N ',stats%n, &
                    &' MEAN MEDIAN RMS P95 MAX ',stats%mean,stats%median,stats%rms,stats%p95,stats%maximum
            end associate
        end subroutine write_agreement

    end subroutine consensus_report_exec

    ! The same summary columns describe individual particles, whole projects
    ! and the pooled observations. Empty measurements are blank in every CSV.
    subroutine write_angle_summary( unit, values, pooled )
        integer,  intent(in) :: unit
        real(dp), intent(in) :: values(:)
        logical,  intent(in) :: pooled
        type(angle_summary) :: stats
        call deviation_stats(values,stats)
        if( stats%n==0 )then
            write(unit,'(a)',advance='no') '0,,,,,,'
            if( pooled ) write(logfhandle,'(a)') '>>> NO MEASURED ANGLES TO FITTED CONSENSUS'
            return
        endif
        write(unit,'(i0,5(",",g0),",",i0)',advance='no') stats%n,stats%mean,stats%median,stats%rms, &
            &stats%p95,stats%maximum,stats%n_gt_10
        if( pooled )then
            write(logfhandle,'(a,i0,a,5f10.5)') '>>> ANGLES TO FITTED CONSENSUS (deg) N ',size(values), &
                &' MEAN MEDIAN RMS P95 MAX ',stats%mean,stats%median,stats%rms,stats%p95,stats%maximum
        endif
    end subroutine write_angle_summary

    subroutine write_angle_columns( unit, values )
        integer,  intent(in) :: unit
        real(dp), intent(in) :: values(:)
        integer :: k
        do k=1,size(values)
            if( values(k)<0 )then
                write(unit,'(a)',advance='no') ','
            else
                write(unit,'(a,g0)',advance='no') ',',values(k)
            endif
        enddo
    end subroutine write_angle_columns

end module simple_ptcl_consensus_strategy
