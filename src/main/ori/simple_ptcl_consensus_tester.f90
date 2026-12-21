!@descr: known particle frames, corresponding labels and excluded consensus observations
module simple_ptcl_consensus_tester
use simple_test_utils,     only: assert_true, assert_false
use simple_defs,           only: dp
use simple_defs_consensus, only: pose_observation, consensus_frame, consensus_result, ID_ROT, POSE_ACCEPTED, POSE_SEED, &
    &consensus_fit, consensus_problem, comparison_report, origin_solution, angle_summary, orientation_comparison, &
    &COMPARE_SCORED, COMPARE_UNMEASURED, COMPARE_RELABELLED, COMPARE_REJECTED
use simple_linalg,         only: proper_rotation_3x3
use simple_ori,            only: ori
use simple_oris,           only: oris
use simple_ori_utils,      only: euler2m
use simple_sym,            only: sym, is_valid_pointgroup
use simple_ptcl_consensus, only: label_mapping, vote_labels, fit_consensus, same_alignment, &
    &register_for_comparison, compare_projects, compare_orientations, deviation_stats, solve_origins, shift_se
implicit none
public :: run_all_ptcl_consensus_tests
private

contains

    subroutine run_all_ptcl_consensus_tests()
        integer                :: mapping(2),winner,votes(2),labels(2,3)
        type(pose_observation) :: copies(2,3)
        logical                :: ok
        real(dp)               :: h(3,3),q(3,3),gap
        call check_frame('d2',.false.)
        call check_medoid()
        call check_fixed_reference()
        call check_frame_order()
        call assert_true(is_valid_pointgroup('c99'),'two-digit cyclic order')
        call assert_true(is_valid_pointgroup('D99'),'two-digit dihedral order')
        call assert_false(is_valid_pointgroup('c100'),'cyclic order must fit the stored group name')
        call assert_false(is_valid_pointgroup('D100'),'dihedral order must fit the stored group name')
        call check_partial_origin()
        call check_frozen_pass()
        call check_many_frames()
        call check_frame('c4',.false.)
        call check_frame('d7',.false.)
        call check_frame('t',.false.)
        call check_frame('o',.false.)
        call check_frame('i',.false.)
        call check_frame('c1',.false.)
        call check_frame('c1',.true.)
        labels = 1
        copies = pose_observation()
        call assert_false(same_alignment(copies,labels,1,2),'empty intersection')
        copies%valid = .true.
        copies(1,1)%valid = .false.
        call assert_true(same_alignment(copies,labels,1,2),'inherited 2D poses after selection')
        copies(1,2)%xy = [1._dp,2._dp]
        call assert_false(same_alignment(copies,labels,1,2),'independent 2D shift')
        copies(1,2)%xy = 0
        copies(2,3)%r = euler2m([0.,0.,3.])
        call assert_false(same_alignment(copies,labels,1,2),'independent in-plane angle')
        h = ID_ROT
        h(3,3) = -0.1_dp
        call proper_rotation_3x3(h,q,gap,ok)
        call assert_true(ok .and. maxval(abs(q-ID_ROT))<1.e-12_dp,'proper projection of a reflection')
        h = 0
        h(1,1) = 1
        call proper_rotation_3x3(h,q,gap,ok)
        call assert_false(ok,'nonunique proper rotation')
        call label_mapping(reshape([1,10,12,0],[2,2]),.false.,mapping,ok,legacy=.false.)
        call assert_true(ok .and. all(mapping==[2,1]),'permutation')
        call label_mapping(reshape([1,1,1,1],[2,2]),.false.,mapping,ok,legacy=.false.)
        call assert_false(ok,'ambiguous permutation')
        call label_mapping(reshape([1,1,1,1],[2,2]),.false.,mapping,ok,legacy=.true.)
        call assert_true(.not.ok .and. all(mapping==[1,2]),'pooled ties retain the first permutation')
        call label_mapping(reshape([100,11,0,1],[2,2]),.false.,mapping,ok,legacy=.true.)
        call assert_true(.not.ok .and. all(mapping==[1,2]),'weak pooled match is reported without losing labels')
        call label_mapping(reshape([10,6,0,1],[2,2]),.true.,mapping,ok,legacy=.false.)
        call assert_true(ok .and. all(mapping==1),'two classes may map to one')
        call vote_labels([2,1],votes,winner,ok)
        call assert_true(ok .and. winner==2,'anchor tie')
        call vote_labels([0,0],votes,winner,ok)
        call assert_true(winner==0,'unanimous rejection')
    end subroutine run_all_ptcl_consensus_tests

    subroutine check_medoid()
        type(sym)               :: group
        type(pose_observation)  :: obs(3,5)
        type(consensus_result)  :: poses(5)
        integer                 :: labels(5)
        type(comparison_report) :: report
        type(angle_summary)     :: stats
        call group%new('d2')
        obs = pose_observation()
        obs%valid = .true.
        poses = consensus_result()
        poses%status = POSE_ACCEPTED
        poses(1)%r = euler2m([0.,0.,1.])
        labels = 1
        ! The second observation is a D2 mate of a -1 degree in-plane turn.
        obs(1,1)%r = euler2m([0.,0.,4.])
        obs(2,1)%r = euler2m([0.,0.,179.])
        obs(3,1)%r = euler2m([0.,0.,-3.])
        obs(1,2)%r = euler2m([0.,0.,0.001])
        obs(3,2)%r = euler2m([0.,0.,-0.001])
        obs(1,3)%valid = .false.
        obs(2,3)%r = euler2m([0.,0.,60.])
        obs(2,4)%valid = .false.
        poses(5)%status = POSE_SEED
        obs(2,5)%r = euler2m([0.,0.,70.])
        call compare_projects(obs,poses,labels,group,report)
        call assert_true(report%medoid==2 .and. report%ncommon==2,'closest project on common accepted rows only')
        call assert_true(maxval(abs(report%fitted(:,1)-[3._dp,2._dp,4._dp]))<1.e-4_dp,'each project compared to fitted D2 pose')
        call assert_true(report%fitted(1,3)<0 .and. abs(report%fitted(2,3)-60)<1.e-5_dp,'missing pose skipped, measured outlier retained')
        call assert_true(all(report%fitted(:,5)<0),'fallback pose cannot serve as fitted reference')
        ! Both the near-180 degree source angle and the symmetry operator come from single precision.
        call assert_true(maxval(abs(report%scores-[3.00075_dp,1.7505_dp,2.25075_dp]))<1.e-4_dp,'mean pair angles exclude self comparisons')
        call assert_true(maxval(abs(report%angles([1,3],1)-[5._dp,2._dp]))<1.e-4_dp,'D2 mate distances')
        call assert_true(report%angles(2,1)<0,'medoid is excluded from its own deviations')
        call assert_true(abs(report%angles(1,2)-0.001_dp)<1.e-7_dp,'sub-centidegree deviation')
        call assert_true(report%angles(1,3)<0 .and. abs(report%angles(3,3)-60)<1.e-5_dp,'partial overlap retains large errors')
        call assert_true(all(report%angles(:,4)<0),'missing medoid cannot supply a reference')
        call assert_true(abs(report%angles(1,5)-70)<1.e-5_dp,'raw observations on a fallback row')
        call assert_true(abs(report%spreads(1)%rms-sqrt(26._dp))<1.e-4_dp,'three distinct pairs')
        call assert_true(report%spreads(4)%npairs==1 .and. all(report%order(:2)==[3,5]),'rank even without medoid or accepted pose')
        call deviation_stats([1._dp,2._dp,3._dp,4._dp],stats)
        call assert_true(maxval(abs([stats%mean,stats%median,stats%rms,stats%p95,stats%maximum]- &
            &[2.5_dp,2.5_dp,sqrt(7.5_dp),3.85_dp,4._dp]))<1.e-10_dp,'angular summaries')
        labels(1) = 0
        obs(1,2)%valid = .false.
        call compare_projects(obs,poses,labels,group,report)
        call assert_true(report%medoid==0 .and. report%ncommon==0 .and. all(report%angles<0),'no common basis for ranking')
        call assert_true(all(report%fitted(:,1)<0) .and. count(report%fitted>=0)==6,'fitted angles survive without a medoid')
        obs = pose_observation()
        obs%valid = .true.
        call compare_projects(obs,poses,labels,group,report)
        call assert_true(report%medoid==1 .and. maxval(abs(report%scores))<1.e-12_dp,'equal scores use first listed project')
        call group%kill
    end subroutine check_medoid

    subroutine check_fixed_reference()
        integer,     parameter   :: N = 48
        class(oris), allocatable :: ref,trial
        type(orientation_comparison) :: result
        type(sym)                    :: group
        character(len=256)           :: msg
        real                         :: euls(3)
        integer                      :: i,s
        allocate(oris :: ref,trial)
        call ref%new(N,is_ptcl=.true.)
        call trial%new(N,is_ptcl=.true.)
        call group%new('d2')
        do i=1,N
            s = merge(1,2,i<=N/2)
            call ref%set_state(i,s)
            call trial%set_state(i,3-s)
            call ref%set(i,'eo',mod(i,2))
            call trial%set(i,'eo',mod(i,2))
            call ref%set(i,'updatecnt',1)
            call trial%set(i,'updatecnt',1)
            euls = real([mod(53*i,360),mod(43*i,173),mod(113*i,360)])
            call ref%set_euler(i,euls)
            euls(3) = modulo(euls(3)+merge(180.,0.,s==2)+merge(30.,6.,i==3),360.)
            call trial%set_euler(i,euls)
        enddo
        call ref%set(1,'updatecnt',0)
        call trial%set(2,'updatecnt',0)
        call compare_orientations(ref,trial,group,result,msg)
        call assert_true(len_trim(msg)==0,'compare to fixed reference '//trim(msg))
        if( len_trim(msg)==0 )then
            call assert_true(all(result%state_map==[2,1]),'fixed reference state correspondence')
            call assert_true(all(result%frames(:,2)%hand==1),'fixed reference mirrored state')
            call assert_true(all(result%angles(:2)<0) .and. result%summary%n==N-2,'exclude both missing poses')
            call assert_true(result%summary%n_gt_10==1 .and. abs(result%angles(3)-30)<1.e-4_dp,'retain measured outlier')
            call assert_true(maxval(abs(result%angles(4:)-6))<1.e-4_dp,'candidate never moves the fixed reference')
            call assert_true(abs(result%summary%mean-(6._dp+24._dp/(N-2)))<1.e-4_dp,'fixed reference mean')
            call assert_true(result%outcome(1)==0 .and. result%outcome(2)==COMPARE_UNMEASURED,'reference set and missing candidate pose')
            call assert_true(count(result%outcome==COMPARE_SCORED)==N-2,'every other reference pose is scored')
        endif
        ! A candidate that drops one particle and moves another to the other state keeps both in the reference set.
        call trial%set_state(5,1)
        call trial%set_state(6,0)
        call compare_orientations(ref,trial,group,result,msg)
        call assert_true(len_trim(msg)==0,'compare a candidate with fewer usable rows '//trim(msg))
        if( len_trim(msg)==0 )then
            call assert_true(result%outcome(5)==COMPARE_RELABELLED .and. result%angles(5)<0,'relabelled row is not scored')
            call assert_true(result%outcome(6)==COMPARE_REJECTED .and. result%angles(6)<0,'rejected row is not scored')
            call assert_true(count(result%outcome>0)==N-1 .and. result%summary%n==N-4,'coverage keeps the dropped rows')
        endif
        call trial%set_state(5,2)
        call trial%set_state(6,2)
        call trial%set(4,'eo',1)
        call compare_orientations(ref,trial,group,result,msg)
        call assert_true(len_trim(msg)>0 .and. .not.allocated(result%angles),'half mismatch returns no stale comparison')
        call group%kill()
        call ref%kill()
        call trial%kill()
    end subroutine check_fixed_reference

    ! Reorder corresponding rows in both fields, keeping the same particles and halves.
    ! A fit to alternate rows alone absorbs one sign of the six-degree error.
    subroutine check_frame_order()
        integer,     parameter   :: N = 48
        class(oris), allocatable :: ref,trial
        type(orientation_comparison) :: result
        type(consensus_problem)      :: data
        type(consensus_fit)          :: sol
        type(sym)                    :: group
        character(len=256)           :: msg
        real                         :: euls(3)
        integer                      :: i,k,row,pass
        allocate(oris :: ref,trial)
        call ref%new(2*N,is_ptcl=.true.)
        call trial%new(2*N,is_ptcl=.true.)
        call group%new('c4')
        allocate(data%obs(2,N),data%tied(N),sol%frames(2))
        data%rows = [(i,i=1,N)]
        data%tied = .false.
        data%obs%valid = .true.
        data%obs(1,:)%frame = 1
        data%obs(2,:)%frame = 2
        sol%frames%project = [1,2]
        do pass=1,2
            do i=1,2*N
                k = (i+1)/2
                if( pass==2 )then
                    select case(mod(k,4))
                        case(2)
                            k = k+1
                        case(3)
                            k = k-1
                    end select
                endif
                row = 2*k-mod(i,2)
                call ref%set_state(i,1)
                call trial%set_state(i,1)
                call ref%set(i,'eo',mod(i,2))
                call trial%set(i,'eo',mod(i,2))
                call ref%set(i,'indstk',row)
                call trial%set(i,'indstk',row)
                call ref%set(i,'updatecnt',1)
                call trial%set(i,'updatecnt',1)
                euls = real([mod(53*row,360),mod(43*row,173),mod(113*row,360)])
                call ref%set_euler(i,euls)
                euls(1) = modulo(euls(1)+merge(6.,-6.,mod(k,2)==1),360.)
                call trial%set_euler(i,euls)
                if( mod(i,2)/=0 ) cycle
                data%obs(1,i/2)%r = ref%get_mat(i)
                data%obs(2,i/2)%r = trial%get_mat(i)
            enddo
            call compare_orientations(ref,trial,group,result,msg)
            call assert_true(len_trim(msg)==0,'C4 fixed reference registration '//trim(msg))
            if( len_trim(msg)==0 )then
                call assert_true(all(abs(result%angles-6._dp)<1.e-4_dp),'both orders retain six-degree candidate errors')
            endif
            call fit_consensus(data,group,sol,msg)
            call assert_true(len_trim(msg)==0,'C4 consensus registration '//trim(msg))
            if( len_trim(msg)/=0 ) cycle
            call assert_true(all(sol%poses%status==POSE_ACCEPTED),'both orders retain all particles')
            call assert_true(maxval(abs(sol%frames(2)%q-ID_ROT))<1.e-5_dp,'balanced errors give zero frame twist')
        enddo
        call group%kill
        call ref%kill
        call trial%kill
    end subroutine check_frame_order

    subroutine check_frozen_pass()
        type(consensus_problem) :: data
        type(consensus_fit)     :: sol
        type(sym)               :: group
        character(len=256)      :: msg
        integer                 :: i
        real(dp)                :: seed_pose(3,3)
        integer, parameter :: N = 48
        call group%new('c1')
        allocate(data%obs(2,N),data%tied(N),sol%frames(2))
        data%planar = .true.
        data%rows = [(i,i=1,N)]
        data%tied = .false.
        data%obs%valid = .true.
        data%obs(1,:)%frame = 1
        data%obs(2,:)%frame = 2
        sol%frames%project = [1,2]
        ! The small residual moves the fitted frame by 0.00033 degrees. Row 2
        ! enters the agreeing set on the frozen pass, below the frame tolerance.
        data%obs(2,2)%r = euler2m([0.,0.,10.00015])
        data%obs(2,4)%r = euler2m([0.,0.,0.015])
        ! Balance the initial all-row fit with a negative outlier outside the gate.
        data%obs(2,8)%r = euler2m([0.,0.,-10.015])
        data%obs(:,6)%valid = .false.
        data%seed = 231
        call fit_consensus(data,group,sol,msg)
        call assert_true(len_trim(msg)==0 .and. sol%sweeps==1 .and. sol%changed==1,'boundary crossing on frozen pass')
        call assert_true(sol%poses(2)%status==POSE_ACCEPTED,'frozen pass supplies the written pose')
        seed_pose = sol%poses(6)%r
        call fit_consensus(data,group,sol,msg)
        call assert_true(maxval(abs(seed_pose-sol%poses(6)%r))<1.e-12_dp,'repeated seed')
        data%seed = 232
        call fit_consensus(data,group,sol,msg)
        call assert_true(maxval(abs(seed_pose-sol%poses(6)%r))>1.e-4_dp,'search fallback uses run seed')
        ! Row 2 enters on sweep two. Its effect exceeds the absolute frame
        ! tolerance but stays within the radius over the frame's support.
        data%obs(2,2)%r = euler2m([0.,0.,10.01])
        data%obs(2,4)%r = euler2m([0.,0.,5.])
        data%obs(2,8)%r = euler2m([0.,0.,-15.])
        call fit_consensus(data,group,sol,msg)
        call assert_true(len_trim(msg)==0 .and. sol%sweeps==2,'single boundary row in a small planar class')
        call assert_true(sol%poses(2)%status==POSE_ACCEPTED,'small class remains supported')
        call group%kill
    end subroutine check_frozen_pass

    ! Twenty projects agree exactly; the anchor is 30 degrees off on four rows. Every direct
    ! registration takes the same 2.4 degree bias from those rows, which the sweeps must remove.
    subroutine check_many_frames()
        integer, parameter :: N = 48, NP = 20
        type(consensus_problem) :: data
        type(consensus_fit)     :: sol
        type(sym)               :: group
        character(len=256)      :: msg
        real(dp)                :: truth(3,3,NP),b(3,3),err
        integer                 :: i,j
        call group%new('c1')
        allocate(data%obs(NP,N),data%tied(N),sol%frames(NP))
        data%rows = [(i,i=1,N)]
        data%tied = .false.
        data%seed = 233
        truth(:,:,1) = ID_ROT
        do j=2,NP
            truth(:,:,j) = euler2m(real([mod(37*j,360),3+mod(29*j,170),mod(71*j,360)]))
        enddo
        sol%frames%project = [(j,j=1,NP)]
        do i=1,N
            b = euler2m(real([mod(53*i,360),mod(43*i,173),mod(113*i,360)]))
            do j=1,NP
                data%obs(j,i)%r = matmul(b,transpose(truth(:,:,j)))
                data%obs(j,i)%frame = j
                data%obs(j,i)%valid = .true.
            enddo
            if( mod(i,12)==0 ) data%obs(1,i)%r = matmul(b,real(euler2m([0.,30.,0.]),dp))
        enddo
        call fit_consensus(data,group,sol,msg)
        call assert_true(len_trim(msg)==0,'twenty frames converge '//trim(msg))
        if( len_trim(msg)==0 )then
            call assert_true(sol%sweeps<=5,'common frame rotation removed within a few sweeps')
            err = maxval([(maxval(abs(sol%frames(j)%q-truth(:,:,j))),j=2,NP)])
            call assert_true(err<1.e-5_dp,'frames free of the anchor outliers')
            call assert_true(all(sol%poses%status==POSE_ACCEPTED),'all rows accepted')
            call assert_true(sol%poses(12)%support==NP-1,'anchor outlier left out of its row')
        endif
        call group%kill
    end subroutine check_many_frames

    subroutine check_partial_origin()
        type(consensus_problem) :: data
        type(origin_solution)   :: origin
        logical                 :: keep(2,8)
        real(dp)                :: d(2,3),se
        allocate(data%obs(2,8),origin%offsets(3,2),origin%inv(3,3),origin%nullspace(3,3))
        keep = .true.
        data%obs(1,:)%frame = 1
        data%obs(2,:)%frame = 2
        data%obs(2,:)%xy(1) = 3
        call solve_origins(data,keep,origin)
        d = ID_ROT(1:2,:)/2
        se = shift_se(d,origin%inv,origin%nullspace,2)
        call assert_true(origin%rank==2 .and. abs(origin%offsets(1,2)-3)<1.e-6_dp,'unobserved axial origin')
        call assert_true(abs(se-0.1875_dp)<1.e-6_dp,'projected shift is determined')
        d(1,3) = 1
        call assert_true(shift_se(d,origin%inv,origin%nullspace,2)<0,'projected shift depends on null direction')
    end subroutine check_partial_origin

    subroutine check_frame( name, planar )
        character(len=*), intent(in) :: name
        logical,          intent(in) :: planar
        integer, parameter :: N = 48
        type(sym)              :: group
        type(pose_observation) :: obs(2,N),registered(2,N)
        type(consensus_frame)  :: frames(2)
        type(consensus_result) :: res(N)
        real(dp), allocatable :: ops(:,:,:),bases(:,:,:)
        type(consensus_problem) :: data
        type(consensus_fit)     :: sol
        type(ori)               :: o
        integer                 :: i,j,k,rows(N),labs(N),dim
        logical                 :: tied(N),axial
        real(dp)                :: q(3,3),expected(3),b(3,3),delta
        type(comparison_report) :: report
        character(len=256)      :: msg
        call group%new(name)
        call group%pose_frames(ops,bases,dim,axial)
        do j=1,size(bases,3)
            q = bases(:,:,j)
            do i=1,size(ops,3)
                b = matmul(transpose(q),matmul(ops(:,:,i),q))
                delta = minval([(maxval(abs(b-ops(:,:,k))),k=1,size(ops,3))])
                call assert_true(delta < 2.e-5_dp,name//' frame preserves point group')
            enddo
            if( planar )then
                q = euler2m([0.,0.,39.])
                dim = 2
            else if( axial )then
                q = matmul(q,real(euler2m([0.,0.,23.]),dp))
            else if( dim==3 )then
                q = euler2m([32.,55.,122.])
            endif
            expected = [2.5_dp,-1.8_dp,0.63_dp]
            rows = [(i,i=1,N)]
            tied = .false.
            labs = 1
            frames = consensus_frame()
            frames%project = [1,2]
            do i=1,N
                obs(:,i)%frame = [1,2]
                obs(:,i)%valid = .true.
                b = euler2m(real([mod(53*i,360),mod(43*i,173),mod(113*i,360)]))
                if( planar ) b = euler2m(real([0,0,mod(13*i,360)]))
                obs(1,i)%r = b
                obs(1,i)%xy = [0.5_dp,-0.7_dp]
                b = matmul(b,matmul(ops(:,:,1+mod(i,size(ops,3))),transpose(q)))
                if( .not.planar ) b(1:2,:) = -b(1:2,:)
                obs(2,i)%r = b
                obs(2,i)%xy = obs(1,i)%xy
                if( dim==1 )then
                    obs(2,i)%xy = obs(2,i)%xy+b(1:2,3)*expected(1)
                else if( dim>0 )then
                    obs(2,i)%xy = obs(2,i)%xy+matmul(b(1:2,:dim),expected(:dim))
                endif
            enddo
            obs(:,1)%valid = .false.
            obs(2,2)%xy = obs(2,2)%xy+[10000._dp,0._dp]
            tied(3) = .true.
            data%obs = obs
            data%tied = tied
            data%rows = rows
            data%planar = planar
            sol%frames = frames
            call fit_consensus(data,group,sol,msg)
            frames = sol%frames
            res = sol%poses
            call assert_true(len_trim(msg)==0,name//' fit '//trim(msg))
            if( len_trim(msg)==0 )then
                call assert_true(frames(2)%hand==merge(0,1,planar),name//' relative hand')
                call assert_true(all(res(4:)%status==POSE_ACCEPTED),name//' accepted')
                call assert_true(res(1)%status==POSE_SEED .and. all(res(2:3)%status/=POSE_ACCEPTED),name//' fallback')
                call assert_true(maxval(abs(res(6)%r-obs(1,6)%r))<1.e-5_dp,name//' restored rotation')
                call assert_true(maxval(abs(res(6)%xy-obs(1,6)%xy))<1.e-5_dp,name//' restored shift')
                if( .not.planar )then
                    call register_for_comparison(registered,rows,obs,frames)
                    call compare_projects(registered,res,labs,group,report)
                    call assert_true(report%ncommon==N-3 .and. maxval(report%angles)<1.e-4_dp,name//' compared after frame and hand')
                endif
                if( name=='c1' .and. .not.planar )then
                    frames(2)%q = transpose(q)
                    call register_for_comparison(registered,rows,obs,frames)
                    call compare_projects(registered,res,labs,group,report)
                    call assert_true(report%spreads(6)%rms>30,'transposed frame fault')
                    call assert_true(maxval(abs(obs(2,6)%xy+matmul(obs(2,6)%r(1:2,:),expected)-res(6)%xy))>1,'wrong shift sign fault')
                    call o%new(is_ptcl=.true.)
                    call o%set_euler([32.,55.,122.])
                    obs(2,6)%r = euler2m(o%get_euler())
                    call o%mirror3d()
                    frames(2)%q = ID_ROT
                    frames(2)%q(1:2,:) = -frames(2)%q(1:2,:)
                    call register_for_comparison(registered,rows,obs,frames)
                    call assert_true(maxval(abs(registered(2,6)%r-euler2m(o%get_euler())))<1.e-5_dp,'relative hand vs ori mirror3d')
                    call o%kill()
                else if( name=='d2' )then
                    registered(2,6)%r = matmul(ops(:,:,2),obs(1,6)%r)
                    call compare_projects(registered,res,labs,group,report)
                    call assert_true(report%spreads(6)%rms>10,'left multiplied mate fault')
                endif
                if( dim>0 ) call assert_true(maxval(abs(sol%origins%offsets(:,2)-expected(:dim)))<1.e-5_dp,name//' origin')
            endif
        enddo
        call group%kill
    end subroutine check_frame
end module simple_ptcl_consensus_tester
