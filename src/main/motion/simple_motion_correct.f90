!@descr: the detector repair of a movie's native frames and the tile spectrum of a micrograph, for motion correction
module simple_motion_correct
use simple_core_module_api
use simple_image, only: image
use simple_rnd,   only: rnd_key, rnd_draw_key, rnd_keyed_gasdev, RND_FAM_REPAIR
implicit none

public :: cure_outliers, motion_correct_mic2spec
public :: run_all_motion_correct_tests
private
#include "simple_local_flags.inc"

real, parameter :: NSIGMAS = 6. ! Number of standard deviations for outliers detection

interface
    ! white-box tests (submodule simple_motion_correct_tester, built only with BUILD_TESTS=ON)
    module subroutine run_all_motion_correct_tests()
    end subroutine run_all_motion_correct_tests
end interface

contains

    ! Finds the pixels whose sum over the frames is an outlier and gives each, in every frame, the median of its
    ! sound neighbours or, where too few are sound, a keyed draw (draw_scope: the run's seed, the movie and the
    ! repair's pass). With l_eer the zeros of the gain, gain_img, are repaired too. pos_outliers are the pixels of
    ! the statistical detection, not allocated when it finds none
    subroutine cure_outliers( frames, draw_scope, l_eer, gain_img, pos_outliers )
        class(image),         intent(inout) :: frames(:)
        type(rnd_key),        intent(in)    :: draw_scope
        logical,              intent(in)    :: l_eer
        class(image),         intent(inout) :: gain_img
        integer, allocatable, intent(out)   :: pos_outliers(:,:)
        integer, parameter   :: hwinsz = 5
        real,    allocatable :: rsum(:,:), new_vals(:,:), vals(:)
        integer, allocatable :: pos_outliers_here(:,:)
        type(rnd_key) :: key
        real          :: ave, sdev, var, lthresh,uthresh, l,u,localave
        integer       :: ldim(3), nframes, iframe, noutliers, i,j,k,ii,jj, nvals, winsz, n
        logical, allocatable :: outliers(:,:)
        logical :: err
        ldim    = frames(1)%get_ldim()
        nframes = size(frames)
        allocate(rsum(ldim(1),ldim(2)),source=0.)
        allocate(outliers(ldim(1),ldim(2)))
        ! sum
        do iframe = 1,nframes
            call frames(iframe)%add_rmat2mat_workshare(rsum)
        enddo
        ! outliers detection
        call moment( rsum, ave, sdev, var, err )
        if( sdev<TINY )return
        lthresh   = ave - NSIGMAS * sdev
        uthresh   = ave + NSIGMAS * sdev
        !$omp workshare
        where( rsum<lthresh .or. rsum>uthresh )
            outliers = .true.
        elsewhere
            outliers = .false.
        end where
        !$omp end workshare
        deallocate(rsum)
        ! cure
        noutliers = count(outliers)
        if( noutliers > 0 )then
            write(logfhandle,'(a,1x,i10,2f10.1)') '>>> # DEAD/HOT PIXELS / AVE / SDEV:', noutliers, ave, sdev
            winsz = 2*HWINSZ+1
            nvals = winsz*winsz
            allocate(pos_outliers(2,noutliers))
            ! gather positions for star output only
            k = 0
            do j = 1,ldim(2)
                do i = 1,ldim(1)
                    if( outliers(i,j) )then
                        k = k + 1
                        pos_outliers(:,k) = [i,j]
                    endif
                enddo
            enddo
            ! add eer gain defects for curation but not star output
            if( l_eer .and. gain_img%exists() )then
                call gain_img%add_zero2mask(outliers)
                noutliers = count(outliers)
                if( noutliers > 0 )then
                    write(logfhandle,'(a,1x,i8)') '>>> # DEAD/HOT PIXELS + EER GAIN DEFFECTS:', noutliers
                    ! gather defect positions again for curation
                    allocate(pos_outliers_here(2,noutliers),source=-1)
                    k = 0
                    do j = 1,ldim(2)
                        do i = 1,ldim(1)
                            if( outliers(i,j) )then
                                k = k + 1
                                pos_outliers_here(:,k) = [i,j]
                            endif
                        enddo
                    enddo
                else
                    ! nothing to do
                    return
                endif
            else
                allocate(pos_outliers_here,source=pos_outliers)
            endif
            allocate(new_vals(noutliers,nframes),vals(nvals))
            ave  = ave / real(nframes)
            sdev = sdev / real(nframes)
            uthresh = uthresh / real(nframes)
            lthresh = lthresh / real(nframes)
            ! a drawn value is keyed on the frame and the pixel's place in it, whichever thread repairs the frame
            !$omp parallel do default(shared) private(iframe,k,i,j,n,ii,jj,vals,l,u,localave,key)&
            !$omp proc_bind(close) schedule(static)
            do iframe=1,nframes
                ! calulate new values
                do k = 1,noutliers
                    i = pos_outliers_here(1,k)
                    j = pos_outliers_here(2,k)
                    key = rnd_draw_key(draw_scope, iframe, RND_FAM_REPAIR, reference=(j-1)*ldim(1)+i)
                    n = 0
                    do jj = j-HWINSZ,j+HWINSZ
                        if( jj < 1 .or. jj > ldim(2) ) cycle
                        do ii = i-HWINSZ,i+HWINSZ
                            if( ii < 1 .or. ii > ldim(1) ) cycle
                            if( outliers(ii,jj) ) cycle
                            n = n + 1
                            vals(n) = frames(iframe)%get([ii,jj,1])
                        enddo
                    enddo
                    if( n > 1 )then
                        if( real(n)/real(nvals) < 0.85 )then
                            ! high defect area
                            l = minval(vals(:n))
                            u = maxval(vals(:n))
                            if( abs(u-l) < sdev/1000.0 ) u = uthresh
                            localave = sum(vals(:n)) / real(n)
                            new_vals(k,iframe) = rnd_keyed_gasdev(key, localave, sdev, [l,u])
                        else
                            new_vals(k,iframe) = median_nocopy(vals(:n))
                        endif
                    else
                        new_vals(k,iframe) = rnd_keyed_gasdev(key, ave, sdev, [lthresh,uthresh])
                    endif
                enddo
                ! substitute
                do k = 1,noutliers
                    i = pos_outliers_here(1,k)
                    j = pos_outliers_here(2,k)
                    call frames(iframe)%set([i,j,1], new_vals(k,iframe))
                enddo
            enddo
            !$omp end parallel do
        else
            write(logfhandle,'(a)') '>>> NO DEAD/HOT PIXELS DETECTED'
        endif
    end subroutine cure_outliers

    ! mic2spec calculates the average powerspectrum over a micrograph
    !          the resulting spectrum has dampened central cross and subtracted background
    subroutine motion_correct_mic2spec( img_in, box, speckind, lp_backgr_subtr, img_out )
        class(image),     intent(inout) :: img_in
        integer,          intent(in)    :: box
        character(len=*), intent(in)    :: speckind
        real,             intent(in)    :: lp_backgr_subtr
        type(image),      intent(inout) :: img_out
        real,        allocatable :: rows(:,:,:)
        real(dp),    allocatable :: rmat_sum(:,:,:)
        type(image), allocatable :: tiles(:), tmp(:)
        real    :: smpd
        integer :: ldim(3), i,j, n, hbox, ithr, row
        logical :: outside
        hbox = box/2
        call img_in%ifft
        smpd = img_in%get_smpd()
        ldim = img_in%get_ldim()
        n    = 0
        call img_out%new([box,box,1], smpd)
        call img_out%zero_and_unflag_ft
        ! a row of tiles is summed by one thread in the tiles' order, and the rows after the region in theirs:
        ! the sum does not depend on the team
        allocate(rows(box,box,(ldim(2)-box)/hbox+1), source=0.)
        allocate(tiles(omp_get_max_threads()), tmp(omp_get_max_threads()))
        !$omp parallel do private(i,j,ithr,row) default(shared) schedule(static)&
        !$omp proc_bind(close) reduction(+:n)
        do j = 0,ldim(2)-box,hbox
            row = j/hbox + 1
            do i = 0,ldim(1)-box,hbox
                n    = n+1
                ithr = omp_get_thread_num() + 1
                if( tiles(ithr)%exists() )then
                    call tiles(ithr)%zero_and_unflag_ft
                else
                    call tiles(ithr)%new([box,box,1], smpd, wthreads=.false.)
                    call tmp(ithr)%new([box,box,1], smpd, wthreads=.false.)
                endif
                call img_in%window_slim([i,j], box, tiles(ithr), outside)
                call tiles(ithr)%norm()
                call tiles(ithr)%zero_edgeavg
                call tiles(ithr)%fft()
                call tiles(ithr)%ft2img(speckind, tmp(ithr))
                call tmp(ithr)%add_rmat2mat_workshare(rows(:,:,row))
            enddo
        enddo
        !$omp end parallel do
        allocate(rmat_sum(box,box,1), source=0._dp)
        do row = 1,size(rows,3)
            rmat_sum(:,:,1) = rmat_sum(:,:,1) + real(rows(:,:,row),dp)
        enddo
        call img_out%set_rmat(real(rmat_sum),.false.)
        deallocate(rows,rmat_sum)
        ! average
        call img_out%div(real(n))
        ! post-process
        call img_out%dampen_pspec_central_cross
        call img_out%subtr_backgr(lp_backgr_subtr)
        ! cleanup
        do ithr=1,size(tiles)
            call tiles(ithr)%kill
            call tmp(ithr)%kill
        enddo
    end subroutine motion_correct_mic2spec

end module simple_motion_correct
