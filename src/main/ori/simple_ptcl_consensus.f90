!@descr: label assignment and symmetry-aware consensus of corresponding particle poses in one half
module simple_ptcl_consensus
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use simple_oris,                   only: oris
use simple_defs,                   only: dp, dpi
use simple_defs_consensus,         only: pose_observation, consensus_frame, consensus_result, ID_ROT, MIN_COMMON, &
    & MAX_SWEEPS, RADIUS_ANGLE, RADIUS_PIXELS, SIGMA_PIXELS, MAX_SHIFT_SE, FRAME_MARGIN, MAX_FRAME_ANGLE, &
    & RANDOM_FRAME_PROB, LABEL_OVERLAP_FACTOR, CLASS_MAJORITY_FACTOR, MATCH_TOL, RANK_TOL, NULL_TOL, MATE_CAP, &
    & ROT_TOL, ORIGIN_TOL, MEDOID_TIE_DEG, MIN_RESULTANT, AXIS_TOL, QR_TOL, UNCERTAIN_COST, &
    & consensus_problem, consensus_fit, origin_solution, angular_spread, comparison_report, &
    & orientation_comparison, angle_summary, REPORT_OUTLIER_DEG, MAX_FRAME_CANDIDATES, &
    & POSE_ACCEPTED, POSE_OBSERVED, POSE_UNCERTAIN, POSE_SEED, MAX_EXACT_STATES, &
    & COMPARE_SCORED, COMPARE_UNMEASURED, COMPARE_RELABELLED, COMPARE_REJECTED
use simple_sym,                    only: sym, closest_pose_mate
use simple_linalg,                 only: proper_rotation_3x3, svdcmp
use simple_stat,                   only: median, percentile
use simple_rnd,                    only: rnd_key, rnd_keyed, rnd_scope_key, rnd_draw_key, RND_PROG_CONSENSUS, &
    & RND_PASS_ALIGN, RND_FAM_CONSENSUS_POSE
use simple_srch_sort_loc,          only: hpsort
use simple_ori_utils,              only: euler2m
implicit none
public :: register_for_comparison, compare_projects, deviation_stats
public :: solve_origins, shift_se
public :: read_pose, compare_orientations
public :: label_mapping, vote_labels, fit_consensus, same_alignment
public :: common_frame, weighted_consensus, agreement_radius
private

type :: fit_geometry
    real(dp), allocatable :: ops(:,:,:),bases(:,:,:)
    real(dp)              :: radius,limit
    logical               :: axial,planar,continuous
    integer               :: dim
end type

contains

    ! Apply the same measurement rules to a project input or a fixed validation set.
    subroutine read_pose( os, row, has_updates, planar, pose )
        class(oris),            intent(in)  :: os
        integer,                intent(in)  :: row
        logical,                intent(in)  :: has_updates,planar
        type(pose_observation), intent(out) :: pose
        if( has_updates )then
            if( os%get_int(row,'updatecnt')<=0 ) return
        else if( .not.os%has_been_searched(row) )then
            return
        endif
        if( planar )then
            pose%r = euler2m([0.,0.,os%e3get(row)])
        else
            pose%r = os%get_mat(row)
        endif
        pose%xy = os%get_2Dshift(row)
        pose%valid = all(ieee_is_finite(pose%r)) .and. all(ieee_is_finite(pose%xy))
    end subroutine read_pose

    ! A shared class stack alone does not prove that two particle searches were identical.
    pure logical function same_alignment( obs, source_labels, a, b )
        type(pose_observation), intent(in) :: obs(:,:)
        integer,                intent(in) :: source_labels(:,:)
        integer,                intent(in) :: a,b
        integer :: row
        logical :: common
        same_alignment = .false.
        common = .false.
        do row=1,size(obs,2)
            if( .not.obs(a,row)%valid .or. .not.obs(b,row)%valid ) cycle
            common = .true.
            if( source_labels(a,row)/=source_labels(b,row) ) return
            if( maxval(abs(obs(a,row)%r-obs(b,row)%r))>MATCH_TOL ) return
            if( maxval(abs(obs(a,row)%xy-obs(b,row)%xy))>MATCH_TOL ) return
        enddo
        same_alignment = common
    end function same_alignment

    ! Rows of counts are raw labels, columns are reference labels. Empty labels do not break ties.
    subroutine label_mapping( counts, classes, mapping, ok, legacy )
        integer, intent(in)  :: counts(:,:)
        logical, intent(in)  :: classes
        integer, intent(out) :: mapping(:)
        logical, intent(out) :: ok
        logical, intent(in)  :: legacy
        integer :: candidate(MAX_EXACT_STATES), best, runner, k, l, n
        logical :: used(MAX_EXACT_STATES)
        n = size(counts,1)
        mapping = 0
        ok = .false.
        if( classes )then
            do k=1,n
                l = maxloc(counts(k,:),dim=1)
                if( counts(k,l) > sum(counts(k,:))/CLASS_MAJORITY_FACTOR ) mapping(k) = l
            enddo
            ok = .true.
            return
        endif
        if( n > MAX_EXACT_STATES .or. n /= size(counts,2) ) return
        used = .false.
        best = -1
        runner = -1
        call assign(1,0)
        ! The pooled voter keeps the first maximizing permutation even when
        ! the strict checks below flag it as ambiguous or weak.
        if( runner == best ) return
        do k=1,n
            if( sum(counts(k,:)) == 0 )then
                if( .not.legacy ) mapping(k) = 0
            else
                l = mapping(k)
                if( counts(k,l) == 0 ) return
                if( LABEL_OVERLAP_FACTOR*counts(k,l) < max(sum(counts(k,:)),sum(counts(:,l))) ) return
            endif
        enddo
        ok = .true.
    contains
        recursive subroutine assign( pos, score )
            integer, intent(in) :: pos, score
            integer :: j
            if( pos > n )then
                if( score > best )then
                    runner = best
                    best = score
                    mapping = candidate(:n)
                else if( any(candidate(:n) /= mapping .and. sum(counts,dim=2) > 0) )then
                    runner = max(runner,score)
                endif
                return
            endif
            do j=1,n
                if( used(j) ) cycle
                candidate(pos) = j
                used(j) = .true.
                call assign(pos+1,score+counts(pos,j))
                used(j) = .false.
            enddo
        end subroutine assign
    end subroutine label_mapping

    pure subroutine vote_labels( labels, votes, winner, tied )
        integer, intent(in)  :: labels(:)
        integer, intent(out) :: votes(:), winner
        logical, intent(out) :: tied
        integer :: j,k
        votes = 0
        do j=1,size(labels)
            k = labels(j)
            if( k > 0 ) votes(k) = votes(k)+1
        enddo
        winner = maxloc(votes,dim=1)
        tied = count(votes == votes(winner)) > 1
        if( votes(winner) == 0 )then
            winner = 0
            tied = .false.
        else if( labels(1) > 0 )then
            if( votes(labels(1)) == votes(winner) ) winner = labels(1)
        endif
    end subroutine vote_labels

    pure function z_rotation( angle ) result( r )
        real(dp), intent(in) :: angle
        real(dp) :: r(3,3)
        r = ID_ROT
        r(1,1) = cos(angle)
        r(2,2) = r(1,1)
        r(2,1) = sin(angle)
        r(1,2) = -r(2,1)
    end function z_rotation

    ! (-J) R is (J R J) (-J). Absorb the fixed proper rotation into the mirror frame.
    pure function branch( r, hand ) result( a )
        real(dp), intent(in) :: r(3,3)
        integer,  intent(in) :: hand
        real(dp) :: a(3,3)
        a = r
        if( hand == 1 ) a(1:2,:) = -a(1:2,:)
    end function branch

    pure real(dp) function distance( a, b, ops ) result( angle )
        real(dp), intent(in) :: a(3,3), b(3,3), ops(:,:,:)
        real(dp) :: best, second
        integer  :: mate
        call closest_pose_mate(matmul(transpose(a),b), ops, mate, best, second)
        angle = acos(min(1._dp,max(-1._dp,0.5_dp*(best-1._dp))))
    end function distance

    ! Project the fixed-mate cross product onto the permitted continuous rotation.
    pure subroutine project_frame( h, base, axial, q, ok )
        real(dp), intent(in)  :: h(3,3), base(3,3)
        logical,  intent(in)  :: axial
        real(dp), intent(out) :: q(3,3)
        logical,  intent(out) :: ok
        real(dp) :: b(3,3), x,y,gap
        if( axial )then
            b = matmul(transpose(base),h)
            x = b(1,1)+b(2,2)
            y = b(2,1)-b(1,2)
            ok = hypot(x,y) > MIN_RESULTANT
            q = base
            if( ok ) q = matmul(base,z_rotation(atan2(y,x)))
        else
            call proper_rotation_3x3(h,q,gap,ok)
        endif
    end subroutine project_frame

    ! Direct shared-row fit. Use alternate rows for training and for comparing the branches.
    subroutine register_frame( raw, ref, geometry, frame, ok )
        real(dp),              intent(in)    :: raw(:,:,:),ref(:,:,:)
        type(fit_geometry),    intent(in)    :: geometry
        type(consensus_frame), intent(inout) :: frame
        logical,               intent(out)   :: ok
        real(dp) :: q(3,3), val, loss(size(raw,3)), alt(0:1),train,runner,err
        integer  :: i,k,hand,n,win,train_hand,train_base,choice(0:1)
        logical  :: valid
        associate( ops=>geometry%ops, bases=>geometry%bases, planar=>geometry%planar )
        n = size(raw,3)
        frame%common = n
        ok = .false.
        if( n < MIN_COMMON ) return
        frame%score = huge(1._dp)
        alt = huge(1._dp)
        train = huge(1._dp)
        runner = train
        train_hand = -1
        train_base = -1
        choice = 0
        do hand=0,merge(0,1,planar)
            do k=1,size(bases,3)
                call fit_branch(hand,bases(:,:,k),2,q,valid)
                if( .not.valid ) cycle
                !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close) if(n>512)
                do i=1,n
                    loss(i) = distance(ref(:,:,i),matmul(branch(raw(:,:,i),hand),q),ops)
                enddo
                !$omp end parallel do
                err = median(loss(1:n:2))
                if( err < train )then
                    runner = train
                    train = err
                    train_hand = hand
                    train_base = k
                else
                    runner = min(runner,err)
                endif
                val = median(loss(2:n:2))
                if( val < frame%score(hand) )then
                    alt(hand) = frame%score(hand)
                    frame%score(hand) = val
                    choice(hand) = k
                else
                    alt(hand) = min(alt(hand),val)
                endif
            enddo
        enddo
        win = 0
        if( frame%score(1) < frame%score(0) ) win = 1
        if( frame%score(win) > geometry%limit ) return
        if( min(alt(win),frame%score(1-win))-frame%score(win) < FRAME_MARGIN ) return
        if( train>geometry%limit .or. runner-train<FRAME_MARGIN ) return
        if( train_hand/=win .or. train_base/=choice(win) ) return
        frame%hand = win
        ! The split selects the hand and axis sense only. Use every shared
        ! row in this half before the first agreement gate or comparison.
        call fit_branch(win,bases(:,:,choice(win)),1,frame%q,valid)
        if( .not.valid ) return
        if( planar ) frame%score(1) = -1
        ok = .true.
        end associate
    contains
        subroutine fit_branch( sense, base, stride, rotation, valid_fit )
            integer,  intent(in)  :: sense,stride
            real(dp), intent(in)  :: base(3,3)
            real(dp), intent(out) :: rotation(3,3)
            logical,  intent(out) :: valid_fit
            real(dp) :: h(3,3),a(3,3),b(3,3),best,second,x,y,phi
            integer  :: j,it,mate,order
            associate( ops=>geometry%ops, axial=>geometry%axial )
                order = size(ops,3)
                valid_fit = .false.
                rotation = base
                if( axial )then
                    x = 0
                    y = 0
                    do j=1,n,stride
                        a = matmul(branch(raw(:,:,j),sense),base)
                        b = matmul(transpose(a),ref(:,:,j))
                        if( hypot(b(2,1)-b(1,2),b(1,1)+b(2,2)) < AXIS_TOL ) cycle
                        phi = order*atan2(b(2,1)-b(1,2),b(1,1)+b(2,2))
                        x = x+cos(phi)
                        y = y+sin(phi)
                    enddo
                    if( hypot(x,y) < AXIS_TOL ) return
                    rotation = matmul(base,z_rotation(atan2(y,x)/order))
                endif
                valid_fit = .true.
                if( geometry%continuous )then
                    do it=1,4
                        h = 0
                        do j=1,n,stride
                            a = branch(raw(:,:,j),sense)
                            b = matmul(transpose(a),ref(:,:,j))
                            call closest_pose_mate(matmul(transpose(b),rotation),ops,mate,best,second)
                            h = h+matmul(b,transpose(ops(:,:,mate)))
                        enddo
                        call project_frame(h,base,axial,rotation,valid_fit)
                        if( .not.valid_fit ) exit
                    enddo
                endif
            end associate
        end subroutine fit_branch
    end subroutine register_frame

    ! Eliminate the per-image translations by centring the two detector equations.
    ! QR keeps the working set quadratic in frame count even for very long particle lists.
    subroutine solve_origins( data, keep, origin )
        type(consensus_problem), intent(in)    :: data
        logical,                 intent(in)    :: keep(:,:)
        type(origin_solution),   intent(inout) :: origin
        integer  :: p,i,j,k,n,f,l,dim,nf
        real(dp) :: r(size(origin%inv,1),size(origin%inv,1)+1),row(size(r,2)),mean_d(2,size(r,2))
        real(dp) :: v(size(r,1),size(r,1)),sigma(size(r,1)),coef(size(r,1)),a(size(r,1),size(r,1))
        associate( obs=>data%obs, rank=>origin%rank, offsets=>origin%offsets, &
            &inv=>origin%inv, nullspace=>origin%nullspace )
        dim = size(offsets,1)
        nf = size(offsets,2)
        p = size(r,1)
        rank = 0
        offsets = 0
        inv = 0
        nullspace = 0
        if( p == 0 ) return
        r = 0
        do i=1,size(obs,2)
            n = count(keep(:,i))
            if( n < 2 ) cycle
            mean_d = 0
            do j=1,size(obs,1)
                if( .not.keep(j,i) ) cycle
                f = obs(j,i)%frame
                if( f > 1 )then
                    l = (f-2)*dim
                    mean_d(:,l+1:l+dim) = mean_d(:,l+1:l+dim)+design(obs(j,i)%r,dim)
                endif
                mean_d(:,p+1) = mean_d(:,p+1)+obs(j,i)%xy
            enddo
            mean_d = mean_d/n
            do j=1,size(obs,1)
                if( .not.keep(j,i) ) cycle
                f = obs(j,i)%frame
                do k=1,2
                    row = -mean_d(k,:)
                    if( f > 1 )then
                        l = (f-2)*dim
                        row(l+1:l+dim) = row(l+1:l+dim)+obs(j,i)%r(k,merge(3,1,dim==1):merge(3,dim,dim==1))
                    endif
                    row(p+1) = row(p+1)+obs(j,i)%xy(k)
                    call append_row(r,row)
                enddo
            enddo
        enddo
        a = r(:,1:p)
        call svdcmp(a,sigma,v)
        coef = 0
        do k=1,p
            if( sigma(k) > RANK_TOL*max(1._dp,maxval(sigma)) )then
                rank = rank+1
                inv(:,k) = v(:,k)/sigma(k)
                coef = coef+inv(:,k)*dot_product(a(:,k),r(:,p+1))
            else
                nullspace(:,k) = v(:,k)
            endif
        enddo
        offsets(:,2:) = reshape(coef,[dim,nf-1])
        end associate
    end subroutine solve_origins

    pure function design( r, dim ) result( d )
        real(dp), intent(in) :: r(3,3)
        integer,  intent(in) :: dim
        real(dp) :: d(2,dim)
        if( dim == 1 )then
            d(:,1) = r(1:2,3)
        else
            d = r(1:2,:dim)
        endif
    end function design

    pure subroutine append_row( r, x )
        real(dp), intent(inout) :: r(:,:),x(:)
        real(dp) :: c,s,t,u
        integer  :: j,k
        do k=1,size(r,1)
            if( abs(x(k)) < QR_TOL ) cycle
            t = hypot(x(k),r(k,k))
            c = r(k,k)/t
            s = x(k)/t
            do j=k,size(x)
                u = r(k,j)
                r(k,j) = c*u+s*x(j)
                x(j) = c*x(j)-s*u
            enddo
        enddo
    end subroutine append_row

    ! Test the detector shift, including when the axial origin itself is invisible.
    pure real(dp) function shift_se( d, inv, nullspace, n ) result( se )
        real(dp), intent(in) :: d(:,:),inv(:,:),nullspace(:,:)
        integer,  intent(in) :: n
        real(dp) :: a(2,size(d,2)), v(2,2)
        se = SIGMA_PIXELS/sqrt(real(n,dp))
        if( size(d,2) == 0 ) return
        if( maxval(abs(matmul(d,nullspace))) > NULL_TOL )then
            se = -1
            return
        endif
        a = matmul(d,inv)
        v = matmul(a,transpose(a))
        se = SIGMA_PIXELS*sqrt(1._dp/n+0.5_dp*(v(1,1)+v(2,2)+hypot(v(1,1)-v(2,2),2*v(1,2))))
    end function shift_se

    subroutine particle_mean( data, sol, geo, i, keep )
        type(consensus_problem), intent(in)    :: data
        type(consensus_fit),     intent(inout) :: sol
        type(fit_geometry),      intent(in)    :: geo
        integer,                 intent(in)    :: i
        logical,                 intent(out)   :: keep(:)
        real(dp)      :: b(3,3,size(keep)),xy(2,size(keep)),dist(size(keep),size(keep)),h(3,3),q(3,3)
        real(dp)      :: d(2,size(sol%origins%inv,1))
        real(dp)      :: best,second,delta,mincost,cost,angles(3),se(size(keep))
        logical       :: eligible(size(keep)),cluster(size(keep)),unique,ok
        integer       :: j,k,f,l,m,n,imax,pick,it,mate,dim,seed
        type(rnd_key) :: key
        associate( row=>data%obs(:,i),frames=>sol%frames,ops=>geo%ops,radius=>geo%radius,result=>sol%poses(i), &
            &offsets=>sol%origins%offsets,inv=>sol%origins%inv, &
            &nullspace=>sol%origins%nullspace,tied=>data%tied(i) )
        result = consensus_result()
        keep = .false.
        eligible = row%valid
        n = count(eligible)
        if( n == 0 )then
            key = rnd_scope_key(data%seed,RND_PROG_CONSENSUS,RND_PASS_ALIGN,data%half)
            key = rnd_draw_key(key,data%rows(i),RND_FAM_CONSENSUS_POSE,reference=merge(2,3,data%planar))
            do j=1,3
                key%ordinal = j
                angles(j) = rnd_keyed(key)
            enddo
            angles = [360*angles(1),acos(2*angles(2)-1)*180/dpi,360*angles(3)]
            if( size(offsets,1) == 2 ) angles(1:2) = 0
            result%r = real(euler2m(real(angles)),dp)
            result%status = POSE_SEED
            return
        endif
        dim = size(offsets,1)
        dist = huge(1._dp)
        se = -1
        do j=1,size(row)
            if( .not.eligible(j) ) cycle
            f = row(j)%frame
            b(:,:,j) = matmul(branch(row(j)%r,frames(f)%hand),frames(f)%q)
            xy(:,j) = row(j)%xy
            d = 0
            if( dim > 0 .and. f > 1 )then
                l = (f-2)*dim
                d(:,l+1:l+dim) = design(row(j)%r,dim)
                xy(:,j) = xy(:,j)-matmul(d(:,l+1:l+dim),offsets(:,f))
            endif
            se(j) = shift_se(d,inv,nullspace,1)
            dist(j,j) = 0
            do k=1,j-1
                if( .not.eligible(k) ) cycle
                delta = distance(b(:,:,j),b(:,:,k),ops)/radius
                if( min(se(j),se(k)) >= 0 ) delta = max(delta,norm2(xy(:,j)-xy(:,k))/RADIUS_PIXELS)
                dist(j,k) = delta
                dist(k,j) = delta
            enddo
        enddo
        mincost = huge(1._dp)
        pick = 0
        imax = 0
        unique = .false.
        do j=1,size(row)
            if( .not.eligible(j) ) cycle
            cost = sum(dist(:,j),mask=eligible)
            if( se(j) < 0 .or. se(j) > MAX_SHIFT_SE ) cost = cost+UNCERTAIN_COST
            if( cost < mincost )then
                pick = j
                mincost = cost
            endif
            cluster = dist(:,j) <= 1
            m = count(cluster)
            if( m > imax )then
                keep = cluster
                imax = m
                unique = .true.
            else if( m == imax .and. any(keep.neqv.cluster) )then
                unique = .false.
            endif
        enddo
        result%source = pick
        result%r = b(:,:,pick)
        result%se = se(pick)
        result%status = POSE_UNCERTAIN
        if( se(pick) >= 0 .and. se(pick) <= MAX_SHIFT_SE )then
            result%xy = xy(:,pick)
            result%status = POSE_OBSERVED
        endif
        result%support = imax
        ok = unique .and. imax >= 2 .and. 2*imax > n .and. .not.tied
        do j=1,size(row)
            if( .not.keep(j) ) cycle
            if( any(keep .and. dist(:,j) > 1) ) ok = .false.
        enddo
        if( ok )then
            seed = findloc(keep,.true.,dim=1)
            q = b(:,:,seed)
            d = 0
            do j=1,size(row)
                if( .not.keep(j) ) cycle
                f = row(j)%frame
                if( f == 1 .or. dim == 0 ) cycle
                l = (f-2)*dim
                d(:,l+1:l+dim) = d(:,l+1:l+dim)+design(row(j)%r,dim)/imax
            enddo
            result%se = shift_se(d,inv,nullspace,imax)
            ok = result%se >= 0 .and. result%se <= MAX_SHIFT_SE
        endif
        if( ok )then
            do it=1,2
                h = 0
                do j=1,size(row)
                    if( .not.keep(j) ) cycle
                    call closest_pose_mate(matmul(transpose(q),b(:,:,j)),ops,mate,best,second)
                    h = h+matmul(b(:,:,j),ops(:,:,mate))
                enddo
                call project_frame(h,ID_ROT,dim==2,q,ok)
                if( .not.ok ) exit
            enddo
        endif
        if( .not.ok )then
            keep = .false.
            return
        endif
        result%r = q
        result%xy = 0
        result%source = 0
        result%status = POSE_ACCEPTED
        do j=1,size(row)
            if( keep(j) ) result%xy = result%xy+xy(:,j)/imax
        enddo
        do j=1,size(row)
            if( .not.keep(j) ) cycle
            result%angle = max(result%angle,distance(q,b(:,:,j),ops)*180/dpi)
            result%spread = max(result%spread,norm2(xy(:,j)-result%xy))
        enddo
        end associate
    end subroutine particle_mean

    ! Reuse the packed observations after a half fit. Keep outliers for the independent
    ! repeatability diagnostic, but never compare poses of different output states.
    subroutine register_for_comparison( obs, rows, local, frames )
        type(pose_observation), intent(inout) :: obs(:,:)
        integer,                intent(in)    :: rows(:)
        type(pose_observation), intent(in)    :: local(:,:)
        type(consensus_frame),  intent(in)    :: frames(:)
        integer :: i,j,f,row
        !$omp parallel do default(shared) private(i,j,f,row) schedule(static) proc_bind(close) if(size(rows)>512)
        do i=1,size(rows)
            row = rows(i)
            do j=1,size(obs,1)
                obs(j,row)%valid = local(j,i)%valid
                if( .not.local(j,i)%valid ) cycle
                f = local(j,i)%frame
                obs(j,row)%r = matmul(branch(local(j,i)%r,frames(f)%hand),frames(f)%q)
            enddo
        enddo
        !$omp end parallel do
    end subroutine register_for_comparison

    ! Near zero, acos of a single-precision input trace loses the angles of interest.
    ! Use the skew part of the same winning relative rotation for sin(theta).
    pure real(dp) function deviation_deg( a, b, ops ) result( angle )
        real(dp), intent(in) :: a(3,3),b(3,3),ops(:,:,:)
        real(dp) :: rel(3,3),r(3,3),best,second
        integer  :: mate
        rel = matmul(transpose(a),b)
        call closest_pose_mate(rel,ops,mate,best,second)
        r = matmul(rel,ops(:,:,mate))
        angle = atan2(norm2([r(3,2)-r(2,3),r(1,3)-r(3,1),r(2,1)-r(1,2)]),best-1._dp)*180/dpi
    end function deviation_deg

    ! Rank on common particles. A fitted deviation needs no medoid and includes
    ! each measured same-state pose, even if it missed the agreeing set.
    subroutine compare_projects( obs, poses, labels, group, report )
        type(pose_observation),  intent(in)  :: obs(:,:)
        type(consensus_result),  intent(in)  :: poses(:)
        integer,                 intent(in)  :: labels(:)
        class(sym),              intent(in)  :: group
        type(comparison_report), intent(out) :: report
        real(dp), allocatable :: ops(:,:,:),bases(:,:,:)
        logical :: cyclic
        integer :: i,j,n,nr,dim
        n = size(obs,2)
        nr = size(obs,1)
        allocate(report%angles(nr,n),report%fitted(nr,n),source=-1._dp)
        allocate(report%scores(nr))
        associate( angles=>report%angles, scores=>report%scores, medoid=>report%medoid, ncommon=>report%ncommon )
        medoid = 0
        scores = -1
        call group%pose_frames(ops,bases,dim,cyclic)
        ! Reuse the angle columns for per-run sums until the medoid is known.
        allocate(report%spreads(n))
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close) if(n>512)
        do i=1,n
            if( labels(i)<=0 ) cycle
            call compare_particle(obs(:,i),ops,angles(:,i),report%spreads(i))
        enddo
        !$omp end parallel do
        ncommon = 0
        if( nr>1 )then
            scores = 0
            do i=1,n
                if( poses(i)%status/=POSE_ACCEPTED .or. report%spreads(i)%nposes/=nr ) cycle
                ncommon = ncommon+1
                scores = scores+angles(:,i)
            enddo
        endif
        if( ncommon>0 )then
            scores = scores/real(ncommon,dp)/(nr-1)
            ! In particular, the two scores in a two-run comparison are equal.
            medoid = findloc(scores<=minval(scores)+MEDOID_TIE_DEG,.true.,dim=1)
        else
            scores = -1
        endif
        !$omp parallel do default(shared) private(i,j) schedule(static) proc_bind(close) if(n>512)
        do i=1,n
            angles(:,i) = -1
            if( labels(i)<=0 ) cycle
            if( poses(i)%status==POSE_ACCEPTED )then
                do j=1,nr
                    if( obs(j,i)%valid ) report%fitted(j,i) = deviation_deg(poses(i)%r,obs(j,i)%r,ops)
                enddo
            endif
            if( medoid==0 ) cycle
            if( .not.obs(medoid,i)%valid ) cycle
            do j=1,nr
                if( j==medoid .or. .not.obs(j,i)%valid ) cycle
                angles(j,i) = deviation_deg(obs(min(j,medoid),i)%r,obs(max(j,medoid),i)%r,ops)
            enddo
        enddo
        !$omp end parallel do
        end associate
        report%order = pack([(i,i=1,n)],labels>0)
        call hpsort(report%order,less_consistent)
    contains
        logical function less_consistent( i, j )
            integer, intent(in) :: i,j
            if( report%spreads(i)%rms>report%spreads(j)%rms )then
                less_consistent = .true.
            else if( report%spreads(i)%rms<report%spreads(j)%rms )then
                less_consistent = .false.
            else
                less_consistent = i<j
            endif
        end function less_consistent
    end subroutine compare_projects

    pure subroutine compare_particle( row, ops, totals, result )
        type(pose_observation), intent(in)  :: row(:)
        real(dp),               intent(in)  :: ops(:,:,:)
        real(dp),               intent(out) :: totals(:)
        type(angular_spread),   intent(out) :: result
        integer  :: j,k
        real(dp) :: angle,total,squares
        totals = 0
        result = angular_spread()
        result%nposes = count(row%valid)
        if( result%nposes<2 ) return
        total = 0
        squares = 0
        do j=1,size(row)-1
            if( .not.row(j)%valid ) cycle
            do k=j+1,size(row)
                if( .not.row(k)%valid ) cycle
                angle = deviation_deg(row(j)%r,row(k)%r,ops)
                totals(j) = totals(j)+angle
                totals(k) = totals(k)+angle
                total = total+angle
                squares = squares+angle**2
                if( angle>result%maximum )then
                    result%maximum = angle
                    result%worst = [j,k]
                endif
            enddo
        enddo
        result%npairs = result%nposes*(result%nposes-1)/2
        result%mean = total/result%npairs
        result%rms = sqrt(squares/result%npairs)
    end subroutine compare_particle

    ! The caller supplies just the available comparisons.
    subroutine deviation_stats( degrees, stats )
        real(dp),            intent(in)  :: degrees(:)
        type(angle_summary), intent(out) :: stats
        stats%n = size(degrees)
        if( stats%n==0 ) return
        stats%mean = sum(degrees)/stats%n
        stats%median = percentile(degrees,50._dp)
        stats%rms = norm2(degrees)/sqrt(real(stats%n,dp))
        stats%p95 = percentile(degrees,95._dp)
        stats%maximum = maxval(degrees)
        stats%n_gt_10 = count(degrees>REPORT_OUTLIER_DEG)
    end subroutine deviation_stats

    ! Anchor agreement seeds the origin solve before any shift gate. Trim gross
    ! detector residuals once per source frame, so a bad shift cannot veto the bulk.
    subroutine seed_origins( data, sol, geo, keep )
        type(consensus_problem), intent(in)    :: data
        type(consensus_fit),     intent(inout) :: sol
        type(fit_geometry),      intent(in)    :: geo
        logical,                 intent(inout) :: keep(:,:)
        integer  :: i,j,f
        real(dp) :: b(3,3),limit
        real(dp), allocatable :: residual(:)
        if( geo%dim==0 ) return
        allocate(residual(size(keep,2)))
        do i=1,size(keep,2)
            if( .not.keep(1,i) )then
                keep(:,i) = .false.
                cycle
            endif
            do j=2,size(keep,1)
                if( .not.keep(j,i) ) cycle
                f = data%obs(j,i)%frame
                b = matmul(branch(data%obs(j,i)%r,sol%frames(f)%hand),sol%frames(f)%q)
                keep(j,i) = distance(data%obs(1,i)%r,b,geo%ops)<=geo%radius
            enddo
        enddo
        call solve_origins(data,keep,sol%origins)
        do f=2,size(sol%frames)
            j = sol%frames(f)%project
            residual = -1
            do i=1,size(keep,2)
                if( .not.keep(j,i) .or. data%obs(j,i)%frame/=f ) cycle
                residual(i) = norm2(data%obs(j,i)%xy-data%obs(1,i)%xy- &
                    &matmul(design(data%obs(j,i)%r,geo%dim),sol%origins%offsets(:,f)))
            enddo
            if( .not.any(residual>=0) ) cycle
            limit = max(RADIUS_PIXELS,2*median(pack(residual,residual>=0)))
            where( residual>limit ) keep(j,:) = .false.
        enddo
        call solve_origins(data,keep,sol%origins)
    end subroutine seed_origins

    subroutine prepare_geometry( group, planar, geometry, radius )
        class(sym),         intent(in)  :: group
        logical,            intent(in)  :: planar
        type(fit_geometry), intent(out) :: geometry
        real(dp), optional, intent(in)  :: radius ! of agreement (rad), before the cap of close mates
        integer :: dim,k
        call group%pose_frames(geometry%ops,geometry%bases,dim,geometry%axial)
        geometry%planar = planar
        if( planar )then
            geometry%axial = .true.
            dim = 2
        endif
        geometry%dim = dim
        geometry%continuous = dim>0
        ! Haar ball probability is (theta-sin(theta))/pi. Bound the union over all mates.
        geometry%limit = min(MAX_FRAME_ANGLE,(6*dpi*RANDOM_FRAME_PROB/size(geometry%ops,3))**(1._dp/3))
        geometry%radius = RADIUS_ANGLE
        if( present(radius) ) geometry%radius = radius
        do k=2,size(geometry%ops,3)
            geometry%radius = min(geometry%radius,MATE_CAP*acos(min(1._dp,max(-1._dp,(sum(geometry%ops(:,:,k)*ID_ROT)-1)/2))))
        enddo
    end subroutine prepare_geometry

    ! Compare matched ptcl3D rows without fitting the candidate into the reference.
    ! The project owner establishes image identity before passing the two fields.
    subroutine compare_orientations( reference, candidate, group, result, msg )
        class(oris),                  intent(in)  :: reference,candidate
        class(sym),                   intent(in)  :: group
        type(orientation_comparison), intent(out) :: result
        character(len=*),             intent(out) :: msg
        type(fit_geometry) :: geometry
        type(consensus_frame), allocatable :: frames(:,:)
        type(pose_observation) :: a,b
        integer,  allocatable :: labels(:),raw(:),eo(:),counts(:,:),mapping(:,:),rows(:)
        real(dp), allocatable :: ref(:,:,:),trial(:,:,:),angles(:)
        integer :: i,h,s,n,ns,k,m
        logical :: ok,ref_updates,trial_updates
        msg = ''
        n = reference%get_noris()
        if( n<1 .or. candidate%get_noris()/=n )then
            msg = 'Orientation sets require matching nonempty particle rows'
            return
        endif
        labels = reference%get_all_asint('state')
        raw = candidate%get_all_asint('state')
        eo = reference%get_all_asint('eo')
        ns = max(maxval(labels),maxval(raw))
        if( ns<1 .or. ns>MAX_EXACT_STATES )then
            msg = 'Invalid state range for orientation comparison'
            return
        endif
        ref_updates = any(reference%get_all_asint('updatecnt')>0)
        trial_updates = any(candidate%get_all_asint('updatecnt')>0)
        allocate(counts(ns,ns),mapping(ns,0:1))
        do i=1,n
            if( labels(i)<=0 .or. raw(i)<=0 ) cycle
            if( eo(i)<0 .or. eo(i)>1 .or. eo(i)/=candidate%get_eo(i) )then
                msg = 'Missing or conflicting particle half'
                return
            endif
            if( reference%get_int(i,'stkind')/=candidate%get_int(i,'stkind') .or. &
                &reference%get_int(i,'indstk')/=candidate%get_int(i,'indstk') )then
                msg = 'Particle indices differ between orientation sets'
                return
            endif
        enddo
        do h=0,1
            counts = 0
            do i=1,n
                if( eo(i)/=h .or. labels(i)<=0 .or. raw(i)<=0 ) cycle
                counts(raw(i),labels(i)) = counts(raw(i),labels(i))+1
            enddo
            call label_mapping(counts,.false.,mapping(:,h),ok,legacy=.false.)
            if( .not.ok )then
                msg = 'Ambiguous label correspondence'
                return
            endif
        enddo
        if( any(mapping(:,0)/=mapping(:,1)) )then
            msg = 'Halves disagree on label mapping'
            return
        endif
        call prepare_geometry(group,.false.,geometry)
        allocate(frames(0:1,ns),angles(n))
        angles = -1
        m = maxval([(count(labels==s),s=1,ns)])
        allocate(ref(3,3,m),trial(3,3,m),rows(m))
        do s=1,ns
            do h=0,1
                m = 0
                do i=1,n
                    if( labels(i)/=s .or. eo(i)/=h .or. raw(i)<=0 ) cycle
                    if( mapping(raw(i),h)/=s ) cycle
                    call read_pose(reference,i,ref_updates,.false.,a)
                    call read_pose(candidate,i,trial_updates,.false.,b)
                    if( .not.a%valid .or. .not.b%valid ) cycle
                    m = m+1
                    ref(:,:,m) = a%r
                    trial(:,:,m) = b%r
                    rows(m) = i
                enddo
                associate( frame=>frames(h,s) )
                    frame%raw = findloc(mapping(:,h),s,dim=1)
                    frame%project = 2
                    call register_frame(trial(:,:,:m),ref(:,:,:m),geometry,frame,ok)
                    if( .not.ok )then
                        write(msg,'(a,i0,a,i0)') 'Unresolved candidate registration in state ',s,' half ',h
                        return
                    endif
                    !$omp parallel do default(shared) private(k) schedule(static) proc_bind(close) if(m>512)
                    do k=1,m
                        angles(rows(k)) = deviation_deg(ref(:,:,k),matmul(branch(trial(:,:,k),frame%hand),frame%q),geometry%ops)
                    enddo
                    !$omp end parallel do
                end associate
            enddo
            if( frames(0,s)%hand/=frames(1,s)%hand )then
                msg = 'Halves disagree on relative hand'
                return
            endif
        enddo
        ! Coverage counts every measured reference pose, so a candidate cannot
        ! improve its angles by rejecting or relabelling difficult particles.
        allocate(result%outcome(n),source=0)
        do i=1,n
            if( labels(i)<=0 ) cycle
            call read_pose(reference,i,ref_updates,.false.,a)
            if( .not.a%valid ) cycle
            if( raw(i)<=0 )then
                result%outcome(i) = COMPARE_REJECTED
            else if( mapping(raw(i),eo(i))/=labels(i) )then
                result%outcome(i) = COMPARE_RELABELLED
            else if( angles(i)>=0 )then
                result%outcome(i) = COMPARE_SCORED
            else
                result%outcome(i) = COMPARE_UNMEASURED
            endif
        enddo
        call deviation_stats(pack(angles,angles>=0),result%summary)
        result%state_map = mapping(:,0)
        call move_alloc(frames,result%frames)
        call move_alloc(angles,result%angles)
    end subroutine compare_orientations

    ! The radius (rad) two poses are compared within under group, at most radius and less where its mates are close, and
    ! the part of all rotations within it of a given pose or a mate: what two unrelated pose sets share by chance.
    subroutine agreement_radius( group, radius, chance )
        class(sym), intent(in)    :: group
        real(dp),   intent(inout) :: radius
        real(dp),   intent(out)   :: chance
        type(fit_geometry) :: geo
        call prepare_geometry(group,.false.,geo,radius)
        radius = geo%radius
        chance = size(geo%ops,3)*(radius-sin(radius))/dpi
    end subroutine agreement_radius

    ! The rotation and hand, of those group allows, that bring the poses obs onto ref for the most shared rows, within
    ! radius (rad). No share of the rows has to agree: misaligned ones, or ones in a mate group does not hold, do not
    ! move the answer. frame%score is the share of the shared rows that agrees, in either hand.
    subroutine common_frame( obs, ref, group, radius, frame )
        type(pose_observation), intent(in)    :: obs(:),ref(:)
        class(sym),             intent(in)    :: group
        real(dp),               intent(in)    :: radius
        type(consensus_frame),  intent(inout) :: frame
        type(fit_geometry) :: geo
        real(dp), allocatable :: rel(:,:,:),cand(:,:,:)
        integer,  allocatable :: votes(:)
        real(dp) :: q(3,3,0:1),h(3,3),trial(3,3),best,second,mintrace
        integer  :: hand,i,j,k,n,it,ncand,nrows,stride,most,now,mate
        logical  :: ok
        n = count(obs%valid .and. ref%valid)
        frame%q = ID_ROT
        frame%hand = 0
        frame%score = 0
        frame%common = n
        if( n < MIN_COMMON ) return
        call prepare_geometry(group,.false.,geo,radius)
        mintrace = 1+2*cos(geo%radius)
        nrows = 1
        if( geo%continuous ) nrows = min(n,MAX_FRAME_CANDIDATES)
        stride = n/nrows
        ncand = nrows*size(geo%bases,3)
        allocate(rel(3,3,n),cand(3,3,ncand),votes(ncand))
        do hand=0,1
            j = 0
            do i=1,size(obs)
                if( .not.obs(i)%valid .or. .not.ref(i)%valid ) cycle
                j = j+1
                rel(:,:,j) = matmul(transpose(branch(obs(i)%r,hand)),ref(i)%r)
            enddo
            ! every allowed frame, or the allowed ones nearest to the relative rotation of a row
            do k=1,size(geo%bases,3)
                do i=1,nrows
                    j = (k-1)*nrows+i
                    cand(:,:,j) = geo%bases(:,:,k)
                    if( .not.geo%continuous ) cycle
                    call project_frame(rel(:,:,1+(i-1)*stride),geo%bases(:,:,k),geo%axial,trial,ok)
                    if( ok ) cand(:,:,j) = trial
                enddo
            enddo
            !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
            do i=1,ncand
                votes(i) = nwithin(cand(:,:,i))
            enddo
            !$omp end parallel do
            i = maxloc(votes,dim=1)
            q(:,:,hand) = cand(:,:,i)
            most = votes(i)
            k = 1+(i-1)/nrows
            ! the mean of the rows that agree, as long as it does not lose any
            do it=1,merge(MAX_SWEEPS,0,geo%continuous)
                h = 0
                do j=1,n
                    call closest_pose_mate(matmul(transpose(rel(:,:,j)),q(:,:,hand)),geo%ops,mate,best,second)
                    if( best >= mintrace ) h = h+matmul(rel(:,:,j),transpose(geo%ops(:,:,mate)))
                enddo
                call project_frame(h,geo%bases(:,:,k),geo%axial,trial,ok)
                if( .not.ok ) exit
                now = nwithin(trial)
                if( now < most ) exit
                ok = maxval(abs(trial-q(:,:,hand))) < ROT_TOL
                q(:,:,hand) = trial
                most = now
                if( ok ) exit
            enddo
            frame%score(hand) = real(most,dp)/n
        enddo
        if( frame%score(1) > frame%score(0) ) frame%hand = 1
        frame%q = q(:,:,frame%hand)
    contains
        pure integer function nwithin( r )
            real(dp), intent(in) :: r(3,3)
            real(dp) :: mates(3,3,size(geo%ops,3))
            integer  :: l,m
            do m=1,size(mates,3)
                mates(:,:,m) = matmul(r,geo%ops(:,:,m))
            enddo
            nwithin = 0
            do l=1,n
                do m=1,size(mates,3)
                    if( sum(rel(:,:,l)*mates(:,:,m)) < mintrace ) cycle
                    nwithin = nwithin+1
                    exit
                enddo
            enddo
        end function nwithin
    end subroutine common_frame

    ! One pose per row from pose sets of unequal worth, up to a mate of group, in the frame of the first set: the
    ! mean of the poses within radius (rad) and shift_radius (pixels) of the one that gathers the most weight. A row
    ! on which no two sets agree takes the pose of the heaviest set; the first set wins a tie. sol%frames holds the
    ! registered frame of each set, frame k that of set k.
    subroutine weighted_consensus( obs, weights, group, radius, shift_radius, sol )
        type(pose_observation), intent(in)    :: obs(:,:)
        real(dp),               intent(in)    :: weights(:),radius,shift_radius
        class(sym),             intent(in)    :: group
        type(consensus_fit),    intent(inout) :: sol
        type(consensus_problem) :: data
        type(fit_geometry)      :: geo
        logical, allocatable :: keep(:,:)
        integer :: i,j,n,ns
        ns = size(obs,1)
        n = size(obs,2)
        call prepare_geometry(group,.false.,geo,radius)
        data%obs = obs
        do j=1,ns
            data%obs(j,:)%frame = j
            sol%frames(j)%project = j
        enddo
        sol%origins = origin_solution()
        if( allocated(sol%poses) ) deallocate(sol%poses)
        allocate(sol%poses(n),keep(ns,n))
        associate( o=>sol%origins, p=>geo%dim*(ns-1) )
            allocate(o%offsets(geo%dim,ns),o%inv(p,p),o%nullspace(p,p))
        end associate
        keep = obs%valid
        call seed_origins(data,sol,geo,keep)
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i=1,n
            call weighted_mean(i,sol%poses(i))
        enddo
        !$omp end parallel do
    contains
        subroutine weighted_mean( row, pose )
            integer,                intent(in)  :: row
            type(consensus_result), intent(out) :: pose
            real(dp) :: b(3,3,ns),xy(2,ns),h(3,3),q(3,3),gathered,most,best,second
            logical  :: near(ns),cluster(ns),ok
            integer  :: k,l,mate
            pose = consensus_result()
            if( .not.any(obs(:,row)%valid) ) return
            do k=1,ns
                if( .not.obs(k,row)%valid ) cycle
                b(:,:,k) = matmul(branch(obs(k,row)%r,sol%frames(k)%hand),sol%frames(k)%q)
                xy(:,k) = obs(k,row)%xy
                if( k > 1 ) xy(:,k) = xy(:,k)-matmul(design(obs(k,row)%r,geo%dim),sol%origins%offsets(:,k))
            enddo
            most = -1
            do k=1,ns
                if( .not.obs(k,row)%valid ) cycle
                near = .false.
                do l=1,ns
                    if( .not.obs(l,row)%valid ) cycle
                    near(l) = distance(b(:,:,k),b(:,:,l),geo%ops)<=radius
                    if( near(l) ) near(l) = norm2(xy(:,k)-xy(:,l))<=shift_radius
                enddo
                gathered = sum(weights,mask=near)
                if( gathered <= most ) cycle
                most = gathered
                cluster = near
                pose%source = k
            enddo
            pose%r = b(:,:,pose%source)
            pose%xy = xy(:,pose%source)
            pose%support = count(cluster)
            pose%status = POSE_OBSERVED
            if( pose%support < 2 ) return
            h = 0
            pose%xy = 0
            do k=1,ns
                if( .not.cluster(k) ) cycle
                call closest_pose_mate(matmul(transpose(pose%r),b(:,:,k)),geo%ops,mate,best,second)
                h = h+weights(k)*matmul(b(:,:,k),geo%ops(:,:,mate))
                pose%xy = pose%xy+weights(k)*xy(:,k)/most
            enddo
            call project_frame(h,ID_ROT,.false.,q,ok)
            if( ok ) pose%r = q
            pose%status = POSE_ACCEPTED
        end subroutine weighted_mean
    end subroutine weighted_consensus

    ! Register a single state or class in one half.
    subroutine fit_consensus( data, group, sol, msg )
        type(consensus_problem), intent(in)    :: data
        class(sym),              intent(in)    :: group
        type(consensus_fit),     intent(inout) :: sol
        character(len=*),        intent(out)   :: msg
        type(fit_geometry) :: geometry
        real(dp), allocatable :: raw(:,:,:),ref(:,:,:),prev_offsets(:,:),fitted(:,:,:)
        logical,  allocatable :: mask(:,:),previous(:,:)
        real(dp) :: h(3,3),b(3,3),q(3,3),best,second,change,origin_change
        logical  :: ok,frozen,regauge
        integer  :: dim,nr,n,nf,f,i,j,k,m,p,it,mate,support
        msg = ''
        nr = size(data%obs,1)
        n = size(data%obs,2)
        nf = size(sol%frames)
        if( n<1 .or. nf<2 )then
            msg = 'Insufficient rows or frames'
            return
        endif
        if( allocated(sol%poses) ) deallocate(sol%poses)
        sol%origins = origin_solution()
        allocate(sol%poses(n))
        call prepare_geometry(group,data%planar,geometry)
        dim = geometry%dim
        associate( obs=>data%obs, tied=>data%tied, frames=>sol%frames,poses=>sol%poses, &
            &ops=>geometry%ops,bases=>geometry%bases,axial=>geometry%axial,continuous=>geometry%continuous )
        p = dim*(nf-1)
        allocate(raw(3,3,n),ref(3,3,n),mask(nr,n),previous(nr,n),prev_offsets(dim,nf),fitted(3,3,nf))
        associate( o=>sol%origins )
            allocate(o%offsets(dim,nf),o%inv(p,p),o%nullspace(p,p))
        end associate
        mask = obs%valid
        do i=1,n
            if( tied(i) ) mask(:,i) = .false.
        enddo
        frames(1)%q = ID_ROT
        frames(1)%common = count(mask(1,:))
        do f=2,nf
            j = frames(f)%project
            m = 0
            do i=1,n
                if( .not.mask(j,i) .or. .not.mask(1,i) ) cycle
                if( obs(j,i)%frame /= f ) cycle
                m = m+1
                raw(:,:,m) = obs(j,i)%r
                ref(:,:,m) = obs(1,i)%r
            enddo
            call register_frame(raw(:,:,:m),ref(:,:,:m),geometry,frames(f),ok)
            if( .not.ok )then
                write(msg,'(a,i0,a,i0,a,2f10.3)') 'Unresolved registration for project ',j,', shared rows ',m, &
                    &', direct/mirror scores (rad) ',frames(f)%score
                return
            endif
        enddo
        call seed_origins(data,sol,geometry,mask)
        frozen = .false.
        sol%changed = 0
        do it=1,MAX_SWEEPS+1
            if( frozen .or. data%planar ) previous = mask
            !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close) if(n>128)
            do i=1,n
                call particle_mean(data,sol,geometry,i,mask(:,i))
            enddo
            !$omp end parallel do
            if( .not.any(poses%status == POSE_ACCEPTED) )then
                msg = 'No reliable consensus for this group'
                return
            endif
            if( frozen )then
                sol%changed = count(any(previous.neqv.mask,dim=1))
                return
            endif
            if( it>MAX_SWEEPS ) exit
            sol%sweeps = it
            change = 0
            support = n
            if( continuous )then
                ! Refit the anchor too and turn every frame back to it: held fixed, it lets the
                ! frames' common rotation decay only by (nf-1)/nf a sweep. The fixed point is the same.
                do f=1,nf
                    j = frames(f)%project
                    h = 0
                    m = 0
                    do i=1,n
                        if( .not.mask(j,i) .or. obs(j,i)%frame /= f ) cycle
                        m = m+1
                        b = matmul(transpose(branch(obs(j,i)%r,frames(f)%hand)),poses(i)%r)
                        call closest_pose_mate(matmul(transpose(b),frames(f)%q),ops,mate,best,second)
                        h = h+matmul(b,transpose(ops(:,:,mate)))
                    enddo
                    k = 1
                    if( axial .and. frames(f)%q(3,3) < 0 ) k = 2
                    call project_frame(h,bases(:,:,k),axial,fitted(:,:,f),ok)
                    if( f == 1 )then
                        regauge = ok .and. m >= MIN_COMMON
                        if( .not.regauge ) cycle
                    else if( .not.ok .or. m < MIN_COMMON )then
                        msg = 'Frame lost consensus support'
                        return
                    endif
                    support = min(support,m)
                enddo
                do f=2,nf
                    q = fitted(:,:,f)
                    if( regauge ) q = matmul(q,transpose(fitted(:,:,1)))
                    change = max(change,maxval(abs(q-frames(f)%q)))
                    frames(f)%q = q
                enddo
            endif
            origin_change = 0
            if( dim>0 )then
                prev_offsets = sol%origins%offsets
                call solve_origins(data,mask,sol%origins)
                origin_change = max(origin_change,maxval(abs(prev_offsets-sol%origins%offsets)))
            endif
            frozen = change<ROT_TOL .and. origin_change<ORIGIN_TOL
            ! One boundary row can turn a frame by the agreement radius over the frame's
            ! support in a small class. Still evaluate every row with the fit frozen.
            if( data%planar .and. it>1 .and. .not.frozen )then
                if( count(any(previous.neqv.mask,dim=1))==1 )then
                    frozen = change<max(ROT_TOL,geometry%radius/support) .and. origin_change<max(ORIGIN_TOL,RADIUS_PIXELS/n)
                endif
            endif
        enddo
        msg = 'Particle consensus did not converge'
        end associate
    end subroutine fit_consensus

end module simple_ptcl_consensus
