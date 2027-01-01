!@descr: operations on micrographs
module simple_micproc
use simple_core_module_api
use simple_image,     only: image
use simple_image_bin, only: image_bin
implicit none
#include "simple_local_flags.inc"

contains

    function sample_filetab( filetab, nsample ) result(filetab_smpl)
        class(string), intent(in) :: filetab(:)
        integer,       intent(in) :: nsample
        type(string), allocatable :: filetab_smpl(:)
        integer,      allocatable :: inds(:)
        type(ran_tabu) :: rt
        integer        :: n
        n   = size(filetab)
        rt = ran_tabu(n)
        allocate(inds(nsample), source=0)
        call rt%ne_ran_iarr(inds)
        call rt%kill
        allocate(filetab_smpl(nsample))
        filetab_smpl = filetab(inds)
    end function sample_filetab

    subroutine read_mic( micname, mic_out )
        class(string), intent(in)    :: micname ! micrograph file name
        type(image),   intent(inout) :: mic_out
        integer :: nframes, ldim(3)
        real    :: smpd
        call find_ldim_nptcls(micname, ldim, nframes)
        smpd = find_img_smpd(micname)
        if( ldim(3) /= 1 .or. nframes /= 1 ) THROW_HARD('Only for 2D images')
        call mic_out%new(ldim, smpd)
        call mic_out%read(micname)
    end subroutine read_mic

    ! rt_steps: wall seconds of the threshold, the erosion and the background component
    subroutine binarize_mic_den( mic_den, frac_fg, mic_bin, rt_steps )
        use simple_timer, only: clock_count, tdiff
        class(image),     intent(in)  :: mic_den
        real,             intent(in)  :: frac_fg
        class(image_bin), intent(out) :: mic_bin
        real(dp),         intent(out) :: rt_steps(3)
        integer(timer_int_kind) :: tp(0:3) ! clock at the start and after each step
        real                    :: bin_t
        integer                 :: i
        tp(0) = clock_count()
        call mic_bin%transfer2bimg(mic_den)
        call mic_bin%calc_bin_thres(frac_fg, bin_t)
        call mic_bin%binarize(bin_t)
        call mic_bin%set_imat
        tp(1) = clock_count()
        call mic_bin%erode(2) ! two pixels, -8 A
        tp(2) = clock_count()
        call mic_bin%set_largestcc2background
        call mic_bin%inv_bimg()
        tp(3) = clock_count()
        rt_steps = [(tdiff(tp(i), tp(i-1)), i = 1,3)]
    end subroutine binarize_mic_den

    ! draw_scope keys the restarts of the clustering (carbon_draw_scope), so that the flags of a micrograph do not
    ! depend on the process's generator
    subroutine flag_amorphous_carbon( micrograph, picking_mask, draw_scope )
        use simple_histogram, only: histogram
        use simple_rnd,       only: rnd_key, rnd_draw_key, rnd_keyed_partial_shuffle, RND_FAM_CARBON
        class(image),         intent(in)    :: micrograph
        logical, allocatable, intent(inout) :: picking_mask(:,:)
        type(rnd_key),        intent(in)    :: draw_scope
        integer,         parameter   :: K             = 5
        integer,         parameter   :: BOX           = 32 ! multiple of 4
        integer,         parameter   :: NBINS         = 64
        real,            parameter   :: TVD_THRESHOLD = 0.2
        real,            parameter   :: MIN_TVD_DIFF  = 0.05
        real,            parameter   :: MIC_LP        = 15.
        logical,         parameter   :: DEBUG_HERE    = .false.
        type(histogram), allocatable :: hists(:,:)
        logical,         allocatable :: final_mask(:,:)
        type(image),     allocatable :: patches(:)         ! one per thread
        type(histogram) :: khists(K)
        type(image)     :: mic
        real            :: smpd
        integer         :: dims(3), i
        logical         :: found, empty
        found  = .false.
        dims   = micrograph%get_ldim()
        smpd   = micrograph%get_smpd()
        if( allocated(picking_mask) ) deallocate(picking_mask)
        allocate(picking_mask(dims(1),dims(2)),final_mask(dims(1),dims(2)),source=.true.)
        call mic%copy(micrograph)
        allocate(patches(omp_get_max_threads()))
        call clustering_rejection(found)
        if( found ) picking_mask = picking_mask .and. final_mask
        if( DEBUG_HERE ) print *,' % amorphous carbon: ',100.*real(count(.not.picking_mask))/real(product(dims))
        call mic%kill
        do i = 1,size(patches)
            call patches(i)%kill
        enddo
        call khists(:)%kill
        call hists(:,:)%kill
        deallocate(hists)
    contains

        subroutine clustering_rejection( found )
            integer, parameter :: NRESTARTS = 300
            logical, intent(out) :: found
            integer,         allocatable :: kmeans_labels(:), restart_labels(:,:), inds(:)
            real(dp),        allocatable :: restart_scores(:)
            type(histogram), allocatable :: centres(:,:) ! (K, team): a restart's cluster histograms
            type(image)     :: tmpimg, tmpimg2
            type(histogram) :: hist1, hist2
            real            :: bin_vars(K), tmpvec(K), tvd_inter(K-1), kmeans_score, mean, tvd, min_tvd
            integer         :: b,twob,bon2,bon4,i,j,m,n,ilb,jlb,iub,jub,nx,ny,nxy
            integer         :: bin,repeat,ii,jj,carbon,ithr,nthr
            logical         :: mask(dims(1),dims(2)), bin_mask(K), outside, cluster_mask(K-1)
            found = .false.
            ! gradients magnitude image
            call mic%fft
            call mic%bp(0.,MIC_LP)
            call mic%ifft
            call mic%norm
            call mic%gradients_magnitude(tmpimg)
            b     = BOX
            twob  = 2*b
            bon2  = b/2
            bon4  = b/4
            nx    = ceiling(real(dims(1))/real(b))
            ny    = ceiling(real(dims(2))/real(b))
            nxy   = nx*ny
            ! histograms
            allocate(kmeans_labels(nxy), hists(nx,ny))
            !$omp parallel do collapse(2) proc_bind(close) private(i,j,ithr,ii,ilb,jlb,iub,jub)&
            !$omp default(shared)
            do i = 1,nx
                do j =1,ny
                    ithr = omp_get_thread_num() + 1
                    ii  = (i-1)*nx+j
                    ilb = max(1, (i-1)*b-bon2+1)
                    iub = min(ilb+twob-1, dims(1))
                    ilb = iub-twob+1
                    jlb = max(1, (j-1)*b-bon2+1)
                    jub = min(jlb+twob-1, dims(2))
                    jlb = jub-twob+1
                    if(.not.patches(ithr)%exists() ) call patches(ithr)%new([twob,twob,1], smpd, wthreads=.false.)
                    call tmpimg%window_slim([ilb-1,jlb-1],twob, patches(ithr), outside)
                    call hists(i,j)%new(patches(ithr),  NBINS, minmax=[0.,4.])
                enddo
            enddo
            !$omp end parallel do
            ! Cluster patches into K clusters: the restarts on the team, each a k-means on its thread; the restart of the
            ! lowest score wins, the first of equal ones
            do i = 1,K
                call khists(i)%new(hists(1,1))
            enddo
            nthr = omp_get_max_threads()
            allocate(centres(K,nthr), restart_labels(nxy,NRESTARTS), restart_scores(NRESTARTS))
            do ithr = 1,nthr
                do i = 1,K
                    call centres(i,ithr)%new(hists(1,1))
                enddo
            enddo
            !$omp parallel do schedule(dynamic) default(shared) private(repeat,ithr) proc_bind(close)
            do repeat = 1,NRESTARTS
                ithr = omp_get_thread_num() + 1
                call cluster(nxy, nx, ny, K, repeat, centres(:,ithr), restart_scores(repeat), restart_labels(:,repeat))
            enddo
            !$omp end parallel do
            kmeans_score = huge(0.)
            do repeat = 1,NRESTARTS
                if( real(restart_scores(repeat)) < kmeans_score )then
                    kmeans_score  = real(restart_scores(repeat))
                    kmeans_labels = restart_labels(:,repeat)
                endif
            enddo
            call centres(:,:)%kill
            do bin = 1,K
                bin_mask(bin) = count(kmeans_labels==bin) > 0
            enddo
            if( count(bin_mask) == 1 )then
                ! clustering failed, do nothing
                call tmpimg%kill
                return
            endif
            ! histograms for all clusters
            do i = 1,K
                call khists(i)%zero
            enddo
            bin = 0
            do i = 1,nx
                do j =1,ny
                    bin = bin+1
                    call khists(kmeans_labels(bin))%add(hists(i,j))
                enddo
            enddo
            ! deviation from mode
            bin_vars = -1.
            do bin = 1,K
                if( bin_mask(bin) )then
                    mean          = khists(bin)%hmode()
                    bin_vars(bin) = khists(bin)%variance(mean=mean)
                endif
            enddo
            ! sorting by cluster variance
            inds   = (/(i,i=1,K)/)
            tmpvec = bin_vars
            call hpsort(tmpvec, inds)
            ! debug
            if( DEBUG_HERE )then
                do i = 1,K
                    call tmpimg2%copy(tmpimg)
                    j = 0
                    do ii = 1,nx
                        ilb = max(1, (ii-1)*b+1)
                        iub = min(ilb+b-1, dims(1))
                        ilb = iub-b+1
                        do jj =1,ny
                            j = j + 1
                            if( kmeans_labels(j) == inds(i) ) cycle
                            jlb = max(1, (jj-1)*b+1)
                            jub = min(jlb+b-1, dims(2))
                            jlb = jub-b+1
                            do m = ilb,iub
                                do n = jlb,jub
                                    call tmpimg2%set([m,n,1],0.)
                                enddo
                            enddo
                        enddo
                    enddo
                    call tmpimg2%write(string('clusters.mrc'),i)
                enddo
                call mic%write(string('clusters.mrc'),K+1)
                call tmpimg2%kill
            endif
            call tmpimg%kill
            ! Segmentation by agglomerative inter-cluster distance
            tvd_inter = -.1
            do i = 1,K-1
                empty = .true.
                call hist1%new(khists(1))
                do j = 1,i
                    jj = inds(j)
                    if( bin_mask(jj) )then
                        call hist1%add(khists(jj))
                        empty = .false.
                    endif
                enddo
                if( empty ) cycle
                empty = .true.
                call hist2%new(khists(1))
                do j = i+1,K
                    jj = inds(j)
                    if( bin_mask(jj) )then
                        call hist2%add(khists(jj))
                        empty= .false.
                    endif
                enddo
                if( empty ) cycle
                tvd_inter(i) = hist1%tvd(hist2)
                if( DEBUG_HERE )then
                    write(*,'(I6,5F9.4)') i, hist1%variance(), hist2%variance(), hist1%tvd(hist2),&
                        &khists(inds(i))%variance(), khists(inds(i))%mean()
                endif
            enddo
            cluster_mask = tvd_inter > 0.
            carbon       = maxloc(tvd_inter,dim=1)
            tvd          = tvd_inter(carbon)
            min_tvd      = minval(tvd_inter,mask=cluster_mask)
            bin          = findloc(cluster_mask(1:K-1),.true.,dim=1) ! first non-empty cluster
            ! Decision
            found = .false.
            if( bin == 0 )then
                tvd = 0.
            else
                if( carbon == bin ) tvd = 0.
                if( abs(tvd-min_tvd) < MIN_TVD_DIFF ) tvd = 0.
            endif
            found = tvd > TVD_THRESHOLD
            ! Dejection
            if( found )then
                mask = final_mask
                do bin = carbon+1,K
                    n = inds(bin)
                    if( .not.bin_mask(n) ) cycle
                    m     = 0
                    do i = 1,nx
                        ii = min((i-1)*b+1, dims(1)-b+1)
                        do j =1,ny
                            jj = min((j-1)*b+1, dims(2)-b+1)
                            m = m+1
                            if( kmeans_labels(m) == n ) mask(ii:ii+b-1,jj:jj+b-1) = .false.
                        enddo
                    enddo
                enddo
                ! erosion with half window size
                final_mask = mask
                do i = 1,2*nx
                    ilb = max(1, (i-1)*bon2-bon4+1)
                    iub = min(ilb+b-1, dims(1))
                    ilb = iub - b + 1 + bon4
                    iub = iub - bon4
                    do j = 1,2*ny
                        jlb = max(1, (j-1)*bon2-bon4+1)
                        jub = min(jlb+b-1, dims(2))
                        jlb = jub - b + 1 + bon4
                        jub = jub - bon4
                        n = count(mask(ilb-bon4:iub+bon4,jlb-bon4:jub+bon4))
                        if( n == 0   )cycle
                        if( n == b*b )cycle
                        final_mask(ilb:iub,jlb:jub) = .true.
                    enddo
                enddo
                ! dilation with half window size x 2
                mask = final_mask
                do i = 1,2*nx
                    ilb = max(1, (i-1)*bon2-bon4+1)
                    iub = min(ilb+b-1, dims(1))
                    ilb = iub - b + 1 + bon4
                    iub = iub - bon4
                    do j = 1,2*ny
                        jlb = max(1, (j-1)*bon2-bon4+1)
                        jub = min(jlb+b-1, dims(2))
                        jlb = jub - b + 1 + bon4
                        jub = jub - bon4
                        if( all(mask(ilb:iub,jlb:jub)) )then
                            n = count(.not.mask(ilb-bon4:iub+bon4,jlb-bon4:jub+bon4))
                            if( n > 0 )then
                                final_mask(ilb:iub,jlb:jub) = .false.
                            endif
                        endif
                    enddo
                enddo
                mask = final_mask
                do i = 1,2*nx
                    ilb = max(1, (i-1)*bon2-bon4+1)
                    iub = min(ilb+b-1, dims(1))
                    ilb = iub - b + 1 + bon4
                    iub = iub - bon4
                    do j = 1,2*ny
                        jlb = max(1, (j-1)*bon2-bon4+1)
                        jub = min(jlb+b-1, dims(2))
                        jlb = jub - b + 1 + bon4
                        jub = jub - bon4
                        if( all(mask(ilb:iub,jlb:jub)) )then
                            n = count(.not.mask(ilb-bon4:iub+bon4,jlb-bon4:jub+bon4))
                            if( n > 0 )then
                                final_mask(ilb:iub,jlb:jub) = .false.
                            endif
                        endif
                    enddo
                enddo
            endif
            ! cleanup
            call hist1%kill
            call hist2%kill
        end subroutine clustering_rejection

        ! one k-means of the patches' histograms from labels permuted by the restart's keyed draws, on one thread with
        ! its own cluster histograms
        subroutine cluster( n, nx, ny, K, restart, centres, overall_score, labels )
            integer,         intent(in)    :: n, nx, ny, K, restart
            type(histogram), intent(inout) :: centres(K)
            real(dp),        intent(out)   :: overall_score
            integer,         intent(out)   :: labels(n)
            integer, parameter :: nits = 100
            integer  :: pops(K), new_labels(n), i,j,c,cl,it,nk
            real(dp) :: scores(K), kscores(K), prev_score, score
            ! initial labels
            c = 0
            do i = 1,n
                c = c+1
                if( c > K ) c = 1
                labels(i) = c
            enddo
            call rnd_keyed_partial_shuffle(rnd_draw_key(draw_scope, restart, RND_FAM_CARBON), labels, n)
            ! main loop
            prev_score = huge(0.0)
            do it = 1,nits
                scores = 0.d0
                ! centers
                do cl = 1,K
                    call centres(cl)%zero
                    pops(cl) = count(labels==cl)
                    if( pops(cl) == 0 ) cycle
                    do i = 1,nx
                        do j = 1,ny
                            c = (i-1)*ny+j
                            if( labels(c) /= cl )cycle
                            call centres(cl)%add(hists(i,j))
                        enddo
                    enddo
                enddo
                do i = 1,nx
                    do j = 1,ny
                        c = (i-1)*ny+j
                        do cl = 1,K
                            if( pops(cl) > 0 )then
                                kscores(cl) = real(centres(cl)%tvd(hists(i,j)),dp)
                            else
                                kscores(cl) = huge(0.)
                            endif
                        enddo
                        ! current parttioning
                        cl = labels(c)
                        scores(cl) = scores(cl) + kscores(cl)
                        ! new labels
                        new_labels(c) = minloc(kscores,dim=1)
                    enddo
                enddo
                nk     = count(pops>0)
                score  = sum(scores/real(pops,dp),mask=pops>0) / real(nk,dp)
                ! convergence
                if( score < prev_score )then
                    if( abs(score - prev_score) < 1.d-6 ) exit
                endif
                prev_score = score
                labels     = new_labels
            enddo
            overall_score = score
        end subroutine cluster

    end subroutine flag_amorphous_carbon

    ! the scope of the draws of the carbon clustering on a micrograph: the run's seed if one was given and the
    ! micrograph's file name without its folder, so that a micrograph has its flags whatever the worker or the list
    function carbon_draw_scope( micname ) result( draw_scope )
        use simple_rnd, only: rnd_key, rnd_scope_key, rnd_seed_if_given, rnd_lane, RND_PROG_PICK, RND_PASS_CARBON
        class(string), intent(in) :: micname
        type(rnd_key) :: draw_scope
        type(string)  :: fname
        fname      = basename(micname)
        draw_scope = rnd_scope_key(rnd_seed_if_given(), RND_PROG_PICK, RND_PASS_CARBON, rnd_lane(fname%to_fnv1a_int64()))
    end function carbon_draw_scope

    subroutine flag_ice( micrograph, mask )
        class(image), intent(inout) :: micrograph ! the raw micrograph, in real space or as its spectrum
        logical,      intent(inout) :: mask(:,:)  ! picking mask at the size the first pass of picking is performed
        real,        parameter   :: THRESHOLD = 5.
        real,        parameter   :: SMPD_ICE  = ICE_BAND1/2. - 0.15
        integer,     parameter   :: BOX       = 128
        type(image), allocatable :: boximgs(:) ! one per thread
        integer,     allocatable :: corners(:,:), counts(:,:)
        real,        allocatable :: scores(:,:), tile_scores(:)
        type(image) :: img
        real        :: scale, radius, smpd_raw, smpd_shrink
        integer     :: ldim_raw(3), ldim_shrink(3), ldim(3), i, j, ithr, ii, jj, itile, ntiles, nbx, nby
        logical     :: outside
        smpd_raw = micrograph%get_smpd()
        if( smpd_raw > SMPD_ICE ) return
        ldim_raw         = micrograph%get_ldim()
        ldim_shrink(1:2) = shape(mask)
        ldim_shrink(3)   = 1
        smpd_shrink      = real(ldim_raw(1)) / real(ldim_shrink(1))
        scale            = smpd_shrink / SMPD_ICE
        ldim(1:2)        = round2even(real(ldim_shrink(1:2)) * scale)
        ldim(3)          = 1
        radius  = real(BOX)/2.- COSMSKHALFWIDTH
        call img%new(ldim,SMPD_ICE)
        call img%set_ft(.true.)
        if( micrograph%is_ft() )then
            call micrograph%clip(img)
        else
            call micrograph%fft
            call micrograph%clip(img)
            call micrograph%ifft
        endif
        call img%ifft
        ! the tiles' corners in the order their scores add up: half-overlapping boxes, then the boxes at the last x
        ! along y and the boxes at the last y along x
        nbx = max(0, (ldim(1) - BOX/2) / (BOX/2)) ! the boxes along x, as the loops count them
        nby = max(0, (ldim(2) - BOX/2) / (BOX/2))
        allocate(corners(2, nbx*nby + nby + nbx))
        ntiles = 0
        do i = 1,ldim(1)-BOX+1,BOX/2
            do j = 1,ldim(2)-BOX+1,BOX/2
                ntiles = ntiles + 1
                corners(:,ntiles) = [i, j]
            end do
        end do
        do j = 1,ldim(2)-BOX+1,BOX/2
            ntiles = ntiles + 1
            corners(:,ntiles) = [ldim(1)-BOX+1, j]
        end do
        do i = 1,ldim(1)-BOX+1,BOX/2
            ntiles = ntiles + 1
            corners(:,ntiles) = [i, ldim(2)-BOX+1]
        end do
        allocate(tile_scores(ntiles), boximgs(omp_get_max_threads()))
        do ithr = 1,size(boximgs)
            call boximgs(ithr)%new([BOX,BOX,1], SMPD_ICE, wthreads=.false.)
        end do
        call boximgs(1)%memoize_mask_coords
        !$omp parallel do schedule(static) default(shared) private(itile,ithr,outside) proc_bind(close)
        do itile = 1,ntiles
            ithr = omp_get_thread_num() + 1
            call img%window_slim(corners(:,itile) - 1, BOX, boximgs(ithr), outside)
            call boximgs(ithr)%mask2D_soft(radius)
            call boximgs(ithr)%fft
            call boximgs(ithr)%calc_ice_score(tile_scores(itile))
        end do
        !$omp end parallel do
        ! a pixel's score: the mean of its tiles', added in the tiles' order
        allocate(scores(ldim(1),ldim(2)),source=0.)
        allocate(counts(ldim(1),ldim(2)),source=0)
        do itile = 1,ntiles
            i = corners(1,itile)
            j = corners(2,itile)
            scores(i:i+BOX-1,j:j+BOX-1) = scores(i:i+BOX-1,j:j+BOX-1) + tile_scores(itile)
            counts(i:i+BOX-1,j:j+BOX-1) = counts(i:i+BOX-1,j:j+BOX-1) + 1
        end do
        where( counts > 0 ) scores = scores / real(counts)
        scale = real(ldim(1)) / real(ldim_shrink(1))
        do i = 1,ldim_shrink(1)
            ii = min(ldim(1), max(1, nint(scale*real(i))))
            do j = 1,ldim_shrink(2)
                jj = min(ldim(2), max(1, nint(scale*real(j))))
                mask(i,j) = mask(i,j) .and. (scores(ii,jj) < THRESHOLD)
            enddo
        enddo
        if( .not.all(mask) )then
            print *,' % ice: ', 100.-100.*count(mask)/real(product(ldim_shrink))
        endif
        ! cleanup
        call img%kill
        do ithr = 1,size(boximgs)
            call boximgs(ithr)%kill
        end do
    end subroutine flag_ice

end module simple_micproc
