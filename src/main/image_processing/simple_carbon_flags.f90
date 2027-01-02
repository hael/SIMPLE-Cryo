!@descr: the amorphous carbon of micrographs of one size at the picking sampling, flagged by clustering patches
module simple_carbon_flags
use simple_defs,   only: dp
use simple_error,  only: simple_exception
use simple_image,  only: image
use simple_rnd,    only: rnd_key
use simple_string, only: string
implicit none

public :: carbon_flags
private
#include "simple_local_flags.inc"

integer, parameter :: NCLUSTERS     = 5
integer, parameter :: PATCH         = 32  ! a patch's side (pixels), a multiple of 4
integer, parameter :: NBINS         = 64
integer, parameter :: NRESTARTS     = 300 ! the clustering's restarts
real,    parameter :: GRAD_MAX      = 4.  ! the histograms' range of gradient magnitudes, from 0
real,    parameter :: DX            = GRAD_MAX / real(NBINS)
real,    parameter :: TVD_THRESHOLD = 0.2
real,    parameter :: MIN_TVD_DIFF  = 0.05
real,    parameter :: MIC_LP        = 15. ! the low-pass before the gradients (A)

! the storage of the flags of micrographs of one size and sampling: the micrograph filtered and its gradient magnitudes,
! the patches' histograms, the labels of every restart and a thread's clusters, and a mask
type :: carbon_flags
    private
    integer               :: ldim(2) = 0, ngrid(2) = 0 ! the micrographs' size, the patches along each side
    real                  :: smpd = 0.                 ! their sampling (A)
    type(image)           :: img, grad
    real,     allocatable :: pmat(:,:)                 ! (patches, NBINS): the patches' histograms, normalised
    integer,  allocatable :: kmeans_labels(:), restart_labels(:,:)
    real(dp), allocatable :: restart_scores(:)
    real,     allocatable :: sums(:,:,:)               ! (NBINS, NCLUSTERS, team): a restart's clusters' sums of rows
    real,     allocatable :: dists(:,:,:)              ! (patches, NCLUSTERS, team): a restart's patch distances
    integer,  allocatable :: new_labels(:,:)           ! (patches, team)
    logical,  allocatable :: mask(:,:)
    logical               :: exists = .false.
  contains
    procedure :: new
    procedure :: flag
    procedure :: bytes
    procedure :: kill
end type carbon_flags

contains

    ! the storage for micrographs of ldim pixels at sampling smpd (A)
    subroutine new( self, ldim, smpd )
        !$ use omp_lib, only: omp_get_max_threads
        class(carbon_flags), intent(inout) :: self
        integer,             intent(in)    :: ldim(2)
        real,                intent(in)    :: smpd
        integer :: nxy, nthr
        call self%kill
        self%ldim  = ldim
        self%smpd  = smpd
        self%ngrid = ceiling(real(ldim) / real(PATCH))
        nxy        = product(self%ngrid)
        call self%img%new([ldim(1),ldim(2),1], smpd)
        call self%grad%new([ldim(1),ldim(2),1], smpd)
        allocate(self%pmat(nxy,NBINS), self%kmeans_labels(nxy), self%restart_labels(nxy,NRESTARTS),&
            &self%restart_scores(NRESTARTS), self%mask(ldim(1),ldim(2)))
        nthr = 1
        !$ nthr = omp_get_max_threads()
        call team_arrays(self, nthr)
        self%exists = .true.
    end subroutine new

    ! a thread's arrays for a team of nthr
    subroutine team_arrays( self, nthr )
        class(carbon_flags), intent(inout) :: self
        integer,             intent(in)    :: nthr
        integer :: nxy
        nxy = product(self%ngrid)
        if( allocated(self%sums) ) deallocate(self%sums, self%dists, self%new_labels)
        allocate(self%sums(NBINS,NCLUSTERS,nthr), self%dists(nxy,NCLUSTERS,nthr), self%new_labels(nxy,nthr))
    end subroutine team_arrays

    ! free: .false. on the carbon of mic, a micrograph in real space of the size and sampling self was made for; its file
    ! name micname keys the restarts of the clustering, so that its flags depend neither on the micrographs flagged
    ! before it nor on the team
    subroutine flag( self, mic, micname, free )
        !$ use omp_lib,           only: omp_get_max_threads, omp_get_thread_num
        use simple_rnd,           only: rnd_draw_key, rnd_keyed_partial_shuffle, RND_FAM_CARBON
        use simple_srch_sort_loc, only: hpsort
        class(carbon_flags), intent(inout) :: self
        class(image),        intent(in)    :: mic
        class(string),       intent(in)    :: micname
        logical,             intent(out)   :: free(:,:)
        type(rnd_key) :: draw_scope
        real, pointer :: grad(:,:,:)
        real    :: csums(NBINS,NCLUSTERS), h1(NBINS), h2(NBINS), xbins(NBINS), bin_vars(NCLUSTERS)
        real    :: tmpvec(NCLUSTERS), tvd_inter(NCLUSTERS-1), kmeans_score, mode, tvd, min_tvd
        integer :: counts(NBINS), npatches(NCLUSTERS), inds(NCLUSTERS), ldim(3), n1, n2
        integer :: b, twob, bon2, bon4, i, j, m, n, ilb, jlb, iub, jub, nx, ny, nxy, bin, repeat, ii, jj
        integer :: carbon, ithr, nthr
        logical :: bin_mask(NCLUSTERS), cluster_mask(NCLUSTERS-1), found
        if( .not. self%exists ) THROW_HARD('the carbon flags are not made; flag')
        ldim = mic%get_ldim()
        if( any(ldim(1:2) /= self%ldim) )   THROW_HARD('a micrograph of another size; flag')
        if( mic%get_smpd() /= self%smpd )   THROW_HARD('a micrograph of another sampling; flag')
        if( any(shape(free) /= self%ldim) ) THROW_HARD('flags of another size; flag')
        free       = .true.
        draw_scope = carbon_draw_scope(micname)
        ! gradients magnitude image
        call self%img%copy_fast(mic)
        call self%img%fft
        call self%img%bp(0.,MIC_LP)
        call self%img%ifft
        call self%img%norm
        call self%img%gradients_magnitude(self%grad)
        b    = PATCH
        twob = 2*b
        bon2 = b/2
        bon4 = b/4
        nx   = self%ngrid(1)
        ny   = self%ngrid(2)
        nxy  = nx*ny
        ! the patches' histograms, patch (i,j) the row (i-1)*ny+j: the gradient magnitudes of the window of twob around
        ! it in NBINS bins over [0, GRAD_MAX], each row normalised by its pixels
        call self%grad%get_rmat_ptr(grad)
        !$omp parallel do collapse(2) schedule(static) default(shared) private(i,j,ilb,jlb,iub,jub,counts)&
        !$omp proc_bind(close)
        do i = 1,nx
            do j = 1,ny
                ilb = max(1, (i-1)*b-bon2+1)
                iub = min(ilb+twob-1, ldim(1))
                ilb = iub-twob+1
                jlb = max(1, (j-1)*b-bon2+1)
                jub = min(jlb+twob-1, ldim(2))
                jlb = jub-twob+1
                call window_counts(grad(:,:,1), ilb, jlb, twob, counts)
                self%pmat((i-1)*ny+j,:) = real(counts) / real(twob*twob)
            enddo
        enddo
        !$omp end parallel do
        ! Cluster patches into NCLUSTERS clusters: the restarts on the team, each a k-means on its thread; the restart of
        ! the lowest score wins, the first of equal ones
        nthr = 1
        !$ nthr = omp_get_max_threads()
        if( size(self%sums,3) < nthr ) call team_arrays(self, nthr)
        !$omp parallel do schedule(dynamic) default(shared) private(repeat,ithr) proc_bind(close)
        do repeat = 1,NRESTARTS
            ithr = 1
            !$ ithr = omp_get_thread_num() + 1
            call cluster(repeat, self%sums(:,:,ithr), self%dists(:,:,ithr), self%new_labels(:,ithr),&
                &self%restart_scores(repeat), self%restart_labels(:,repeat))
        enddo
        !$omp end parallel do
        kmeans_score       = huge(0.)
        self%kmeans_labels = self%restart_labels(:,1)
        do repeat = 1,NRESTARTS
            if( real(self%restart_scores(repeat)) < kmeans_score )then
                kmeans_score       = real(self%restart_scores(repeat))
                self%kmeans_labels = self%restart_labels(:,repeat)
            endif
        enddo
        do bin = 1,NCLUSTERS
            npatches(bin) = count(self%kmeans_labels==bin)
        enddo
        bin_mask = npatches > 0
        ! clustering failed, do nothing
        if( count(bin_mask) == 1 ) return
        ! the clusters' histograms: the sums of their members' rows
        csums = 0.
        do n = 1,nxy
            csums(:,self%kmeans_labels(n)) = csums(:,self%kmeans_labels(n)) + self%pmat(n,:)
        enddo
        ! deviation from mode: each cluster's spread about the centre of its most populated bin
        xbins    = [(real(i-1) * DX, i = 1,NBINS)]
        bin_vars = -1.
        do bin = 1,NCLUSTERS
            if( bin_mask(bin) )then
                mode          = xbins(maxloc(csums(:,bin), dim=1)) + DX/2.
                bin_vars(bin) = sum(csums(:,bin) * (xbins + (DX/2. - mode))**2) / real(npatches(bin))
            endif
        enddo
        ! sorting by cluster variance
        inds   = [(i, i = 1,NCLUSTERS)]
        tmpvec = bin_vars
        call hpsort(tmpvec, inds)
        ! Segmentation by agglomerative inter-cluster distance
        tvd_inter = -.1
        do i = 1,NCLUSTERS-1
            h1 = 0.
            n1 = 0
            do j = 1,i
                jj = inds(j)
                if( bin_mask(jj) )then
                    h1 = h1 + csums(:,jj)
                    n1 = n1 + npatches(jj)
                endif
            enddo
            if( n1 == 0 ) cycle
            h2 = 0.
            n2 = 0
            do j = i+1,NCLUSTERS
                jj = inds(j)
                if( bin_mask(jj) )then
                    h2 = h2 + csums(:,jj)
                    n2 = n2 + npatches(jj)
                endif
            enddo
            if( n2 == 0 ) cycle
            tvd_inter(i) = tvd_rows(h1 / real(n1), h2 / real(n2))
        enddo
        cluster_mask = tvd_inter > 0.
        carbon       = maxloc(tvd_inter,dim=1)
        tvd          = tvd_inter(carbon)
        min_tvd      = minval(tvd_inter,mask=cluster_mask)
        bin          = findloc(cluster_mask(1:NCLUSTERS-1),.true.,dim=1) ! first non-empty cluster
        ! Decision
        if( bin == 0 )then
            tvd = 0.
        else
            if( carbon == bin ) tvd = 0.
            if( abs(tvd-min_tvd) < MIN_TVD_DIFF ) tvd = 0.
        endif
        found = tvd > TVD_THRESHOLD
        if( .not. found ) return
        ! Dejection
        self%mask = .true.
        do bin = carbon+1,NCLUSTERS
            n = inds(bin)
            if( .not.bin_mask(n) ) cycle
            m = 0
            do i = 1,nx
                ii = min((i-1)*b+1, ldim(1)-b+1)
                do j =1,ny
                    jj = min((j-1)*b+1, ldim(2)-b+1)
                    m = m+1
                    if( self%kmeans_labels(m) == n ) self%mask(ii:ii+b-1,jj:jj+b-1) = .false.
                enddo
            enddo
        enddo
        ! erosion with half window size
        free = self%mask
        do i = 1,2*nx
            ilb = max(1, (i-1)*bon2-bon4+1)
            iub = min(ilb+b-1, ldim(1))
            ilb = iub - b + 1 + bon4
            iub = iub - bon4
            do j = 1,2*ny
                jlb = max(1, (j-1)*bon2-bon4+1)
                jub = min(jlb+b-1, ldim(2))
                jlb = jub - b + 1 + bon4
                jub = jub - bon4
                n = count(self%mask(ilb-bon4:iub+bon4,jlb-bon4:jub+bon4))
                if( n == 0   )cycle
                if( n == b*b )cycle
                free(ilb:iub,jlb:jub) = .true.
            enddo
        enddo
        ! dilation with half window size x 2
        call dilate
        call dilate
    contains

        ! a dilation of the carbon of free by half a patch
        subroutine dilate
            self%mask = free
            do i = 1,2*nx
                ilb = max(1, (i-1)*bon2-bon4+1)
                iub = min(ilb+b-1, ldim(1))
                ilb = iub - b + 1 + bon4
                iub = iub - bon4
                do j = 1,2*ny
                    jlb = max(1, (j-1)*bon2-bon4+1)
                    jub = min(jlb+b-1, ldim(2))
                    jlb = jub - b + 1 + bon4
                    jub = jub - bon4
                    if( all(self%mask(ilb:iub,jlb:jub)) )then
                        n = count(.not.self%mask(ilb-bon4:iub+bon4,jlb-bon4:jub+bon4))
                        if( n > 0 ) free(ilb:iub,jlb:jub) = .false.
                    endif
                enddo
            enddo
        end subroutine dilate

        ! one k-means of the patches' rows from labels permuted by the restart's keyed draws, on one thread with its own
        ! clusters' sums, distances and labels of the next iteration
        subroutine cluster( restart, sums, dists, new_labels, overall_score, labels )
            integer,  intent(in)    :: restart
            real,     intent(inout) :: sums(NBINS,NCLUSTERS)
            real,     intent(inout) :: dists(:,:) ! (patches, NCLUSTERS)
            integer,  intent(inout) :: new_labels(:)
            real(dp), intent(out)   :: overall_score
            integer,  intent(out)   :: labels(:)
            integer, parameter :: NITS = 100
            integer  :: pops(NCLUSTERS), n, i, b, c, cl, it, nk
            real     :: centre
            real(dp) :: scores(NCLUSTERS), kscores(NCLUSTERS), prev_score, score
            n = size(labels)
            ! initial labels
            c = 0
            do i = 1,n
                c = c+1
                if( c > NCLUSTERS ) c = 1
                labels(i) = c
            enddo
            call rnd_keyed_partial_shuffle(rnd_draw_key(draw_scope, restart, RND_FAM_CARBON), labels, n)
            ! the clusters' sums of their members' rows, kept as patches change cluster: a row's values are multiples of
            ! 2**-12, so sums up to 2**12, a cluster of 4096 patches, are exact in any order
            sums = 0.
            pops = 0
            do c = 1,n
                sums(:,labels(c)) = sums(:,labels(c)) + self%pmat(c,:)
                pops(labels(c))   = pops(labels(c)) + 1
            enddo
            ! main loop
            prev_score = huge(0.0)
            do it = 1,NITS
                scores = 0.d0
                ! the patches' distances to each cluster's row, the mean of its members' rows: the total variation
                ! distance summed bin after bin
                do cl = 1,NCLUSTERS
                    if( pops(cl) == 0 ) cycle
                    dists(:,cl) = 0.
                    do b = 1,NBINS
                        centre      = sums(b,cl) / real(pops(cl))
                        dists(:,cl) = dists(:,cl) + abs(centre - self%pmat(:,b))
                    enddo
                    dists(:,cl) = 0.5 * dists(:,cl)
                enddo
                do c = 1,n
                    do cl = 1,NCLUSTERS
                        if( pops(cl) > 0 )then
                            kscores(cl) = real(dists(c,cl),dp)
                        else
                            kscores(cl) = huge(0.)
                        endif
                    enddo
                    ! current partitioning
                    cl = labels(c)
                    scores(cl) = scores(cl) + kscores(cl)
                    ! new labels
                    new_labels(c) = minloc(kscores,dim=1)
                enddo
                nk     = count(pops>0)
                score  = sum(scores/real(pops,dp),mask=pops>0) / real(nk,dp)
                ! convergence
                if( score < prev_score )then
                    if( abs(score - prev_score) < 1.d-6 ) exit
                endif
                prev_score = score
                ! the patches changing cluster move their rows
                do c = 1,n
                    if( new_labels(c) == labels(c) ) cycle
                    sums(:,labels(c))     = sums(:,labels(c))     - self%pmat(c,:)
                    pops(labels(c))       = pops(labels(c))       - 1
                    sums(:,new_labels(c)) = sums(:,new_labels(c)) + self%pmat(c,:)
                    pops(new_labels(c))   = pops(new_labels(c))   + 1
                    labels(c)             = new_labels(c)
                enddo
            enddo
            overall_score = score
        end subroutine cluster

    end subroutine flag

    ! the scope of the draws of the clustering on a micrograph: the run's seed if one was given and the micrograph's file
    ! name without its folder, so that a micrograph has its flags whatever the worker or the list
    function carbon_draw_scope( micname ) result( draw_scope )
        use simple_rnd,    only: rnd_scope_key, rnd_seed_if_given, rnd_lane, RND_PROG_PICK, RND_PASS_CARBON
        use simple_fileio, only: basename
        class(string), intent(in) :: micname
        type(rnd_key) :: draw_scope
        type(string)  :: fname
        fname      = basename(micname)
        draw_scope = rnd_scope_key(rnd_seed_if_given(), RND_PROG_PICK, RND_PASS_CARBON, rnd_lane(fname%to_fnv1a_int64()))
    end function carbon_draw_scope

    ! the counts of the window of side twob at (ilb,jlb) of the gradient magnitudes g in NBINS bins over [0, GRAD_MAX],
    ! values beyond in the end bins; a window starting before the micrograph counts zeros
    subroutine window_counts( g, ilb, jlb, twob, counts )
        real,    intent(in)  :: g(:,:)
        integer, intent(in)  :: ilb, jlb, twob
        integer, intent(out) :: counts(NBINS)
        real    :: v
        integer :: m, n, bin
        counts = 0
        if( ilb < 1 .or. jlb < 1 )then
            counts(1) = twob * twob
            return
        endif
        do n = jlb,jlb+twob-1
            do m = ilb,ilb+twob-1
                v   = min(max(g(m,n), 0.), GRAD_MAX)
                bin = max(1, ceiling(real(NBINS) * v / GRAD_MAX))
                counts(bin) = counts(bin) + 1
            enddo
        enddo
    end subroutine window_counts

    ! the total variation distance of two normalised histograms
    pure real function tvd_rows( p, q )
        real, intent(in) :: p(:), q(:)
        tvd_rows = 0.5 * sum(abs(p - q))
    end function tvd_rows

    ! the bytes of the storage: its two images and its arrays
    function bytes( self ) result( nbytes )
        use, intrinsic :: iso_fortran_env, only: int64
        use simple_imgarr_utils,           only: image_bytes
        class(carbon_flags), intent(in) :: self
        integer(int64) :: nbytes
        nbytes = image_bytes(self%img) + image_bytes(self%grad)
        if( .not. self%exists ) return
        nbytes = nbytes + storage_size(self%pmat, int64) / 8 * (size(self%pmat, kind=int64) +&
            &size(self%sums, kind=int64) + size(self%dists, kind=int64))
        nbytes = nbytes + storage_size(self%kmeans_labels, int64) / 8 * (size(self%kmeans_labels, kind=int64) +&
            &size(self%restart_labels, kind=int64) + size(self%new_labels, kind=int64))
        nbytes = nbytes + storage_size(self%restart_scores, int64) / 8 * size(self%restart_scores, kind=int64)
        nbytes = nbytes + storage_size(self%mask, int64) / 8 * size(self%mask, kind=int64)
    end function bytes

    subroutine kill( self )
        class(carbon_flags), intent(inout) :: self
        call self%img%kill
        call self%grad%kill
        if( allocated(self%pmat) )then
            deallocate(self%pmat, self%kmeans_labels, self%restart_labels, self%restart_scores, self%mask)
        endif
        if( allocated(self%sums) ) deallocate(self%sums, self%dists, self%new_labels)
        self%ldim   = 0
        self%smpd   = 0.
        self%ngrid  = 0
        self%exists = .false.
    end subroutine kill

end module simple_carbon_flags
