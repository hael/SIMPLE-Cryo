!@descr: simple nu filter potts implementation for volume-domain nonuniform filtering
submodule (simple_nu_filter) simple_nu_filter_potts
implicit none
#include "simple_local_flags.inc"

contains

    module subroutine refine_nu_candidate_map_ordered_labels( candmap, n_candidates, beta )
        real,                        intent(in)    :: beta
        integer(kind=NU_LABEL_KIND), intent(inout) :: candmap(:,:,:)
        integer,                     intent(in)    :: n_candidates
        integer(kind=NU_LABEL_KIND), allocatable :: cap(:,:,:)
        integer,                     allocatable :: color_vox(:), color_offsets(:)
        real    :: pair_costs(n_candidates,n_candidates), costs(n_candidates)
        integer :: iter, color, i, j, k, imask, icand, cur_icand, best_icand, ncap
        integer :: nchanged, n_base, ivox
        real    :: e, best_e, site_energy
        if( n_candidates < 2 ) return
        if( .not. allocated(candidate_coords) ) THROW_HARD('candidate_coords not allocated; refine_nu_candidate_map_ordered_labels')
        if( size(candidate_coords) < n_candidates ) &
            &THROW_HARD('candidate_coords size mismatch; refine_nu_candidate_map_ordered_labels')
        if( NU_DEV_OUTPUT .and. nu_l_report )then
            n_base = size(cutoff_finds)
            write(logfhandle,'(A,ES12.4,A,I0,A,I0,A,I0,A,I0)') '>>> NU ordered-label smoothing: beta=', beta, &
                &', max iterations=', NU_LABEL_SMOOTH_MAXITS, ', candidates=', n_candidates, &
                &', base labels=', n_base, ', step tolerance=', NU_LABEL_SMOOTH_STEP_TOL
            write(logfhandle,'(A,I0,A,I0)') '>>> NU ordered-label smoothing neighborhood: ', &
                &NU_LABEL_SMOOTH_NNEIGH, '-connected, color passes=', NU_LABEL_SMOOTH_NCOLORS
            write(logfhandle,'(A,F6.3)') '>>> NU ordered-label smoothing quadratic jump fraction: ', &
                &NU_LABEL_SMOOTH_QUAD_FRAC
            call log_nu_candidate_coords
        endif
        if( beta <= TINY )then
            if( NU_DEV_OUTPUT .and. nu_l_report ) &
                &write(logfhandle,'(A)') '>>> NU ordered-label smoothing skipped: beta <= TINY'
            return
        endif
        ! dmats_mask carries the per-candidate footprint bias (optimize_nu_cutoff_finds), so the smoothing never
        ! promotes a voxel beyond the like-for-like winner it entered with; it only removes fine-label speckle.
        allocate(cap, source=candmap)
        call set_pair_costs(pair_costs)
        if( NU_DEV_OUTPUT .and. nu_l_report )then
            site_energy = calc_nu_label_smooth_site_energy(candmap, beta)
            write(logfhandle,'(A,F12.5)') '>>> NU ordered-label smoothing initial mean site energy: ', site_energy
        endif
        call pack_color_voxels
        do iter = 1, NU_LABEL_SMOOTH_MAXITS
            nchanged = 0
            do color = 0, NU_LABEL_SMOOTH_NCOLORS - 1
                !$omp parallel do schedule(static) default(shared) &
                !$omp private(ivox,i,j,k,imask,icand,cur_icand,best_icand,ncap,costs,e,best_e) &
                !$omp reduction(+:nchanged) proc_bind(close)
                do ivox = color_offsets(color), color_offsets(color+1) - 1
                    imask = color_vox(ivox)
                    i = nu_mask_vox(1,imask)
                    j = nu_mask_vox(2,imask)
                    k = nu_mask_vox(3,imask)
                    ! a voxel capped at the first label keeps it
                    ncap = min(n_candidates, int(cap(i,j,k)))
                    if( ncap < 2 ) cycle
                    call neighborhood_costs(i, j, k, candmap, pair_costs, ncap, costs)
                    cur_icand  = int(candmap(i,j,k))
                    best_icand = cur_icand
                    best_e     = dmats_mask(imask,cur_icand) + beta * costs(cur_icand)
                    do icand = 1, ncap
                        if( icand == cur_icand ) cycle
                        e = dmats_mask(imask,icand) + beta * costs(icand)
                        if( nu_label_smooth_is_better(e, best_e) )then
                            best_e     = e
                            best_icand = icand
                        endif
                    end do
                    if( best_icand /= cur_icand )then
                        nchanged = nchanged + 1
                        candmap(i,j,k) = int(best_icand, kind=NU_LABEL_KIND)
                    endif
                end do
                !$omp end parallel do
            end do
            if( NU_DEV_OUTPUT .and. nu_l_report )then
                site_energy = calc_nu_label_smooth_site_energy(candmap, beta)
                write(logfhandle,'(A,I2,A,I8,A,F12.5)') '>>> NU ordered-label smoothing iteration ', iter, &
                    &' changed voxels: ', nchanged, ', mean site energy: ', site_energy
            endif
            if( nchanged == 0 ) exit
        end do
        deallocate(cap, color_vox, color_offsets)

    contains

        ! the support voxels of each colour, in mask order: colour c's are color_vox(color_offsets(c):color_offsets(c+1)-1)
        subroutine pack_color_voxels
            integer, allocatable :: next(:)
            integer :: c
            allocate(color_offsets(0:NU_LABEL_SMOOTH_NCOLORS), source=0)
            allocate(color_vox(n_nu_mask), next(0:NU_LABEL_SMOOTH_NCOLORS-1))
            do imask = 1, n_nu_mask
                c = nu_label_smooth_color(nu_mask_vox(1,imask), nu_mask_vox(2,imask), nu_mask_vox(3,imask))
                color_offsets(c+1) = color_offsets(c+1) + 1
            end do
            color_offsets(0) = 1
            do c = 0, NU_LABEL_SMOOTH_NCOLORS - 1
                color_offsets(c+1) = color_offsets(c+1) + color_offsets(c)
            end do
            next = color_offsets(0:NU_LABEL_SMOOTH_NCOLORS-1)
            do imask = 1, n_nu_mask
                c = nu_label_smooth_color(nu_mask_vox(1,imask), nu_mask_vox(2,imask), nu_mask_vox(3,imask))
                color_vox(next(c)) = imask
                next(c) = next(c) + 1
            end do
            deallocate(next)
        end subroutine pack_color_voxels

    end subroutine refine_nu_candidate_map_ordered_labels

    module real function estimate_nu_label_smooth_beta( n_candidates )
        integer, intent(in) :: n_candidates
        integer :: imask, icand, nvox
        real    :: best_e, second_e, cur_e, beta_sum
        estimate_nu_label_smooth_beta = 0.
        beta_sum = 0.
        nvox = 0
        if( n_candidates < 2 ) return
        !$omp parallel do schedule(static) default(shared) &
        !$omp private(imask,icand,best_e,second_e,cur_e) reduction(+:beta_sum,nvox) proc_bind(close)
        do imask = 1, n_nu_mask
            best_e   = huge(best_e)
            second_e = huge(second_e)
            do icand = 1, n_candidates
                cur_e = dmats_mask(imask,icand)
                if( cur_e < best_e )then
                    second_e = best_e
                    best_e   = cur_e
                else if( cur_e < second_e )then
                    second_e = cur_e
                endif
            end do
            if( second_e < huge(second_e) )then
                beta_sum = beta_sum + max(0., second_e - best_e)
                nvox = nvox + 1
            endif
        end do
        !$omp end parallel do
        if( nvox > 0 ) estimate_nu_label_smooth_beta = &
            &NU_LABEL_SMOOTH_BETA_FRAC * beta_sum / real(nvox)
    end function estimate_nu_label_smooth_beta

    ! the cost of each candidate (row) beside a neighbour of each label (column)
    subroutine set_pair_costs( pair_costs )
        real, intent(out) :: pair_costs(:,:)
        integer :: icand, jcand
        real    :: jump, step_jump
        do jcand = 1, size(pair_costs,2)
            do icand = 1, size(pair_costs,1)
                jump = abs(candidate_coords(icand) - candidate_coords(jcand))
                pair_costs(icand,jcand) = 0.
                if( jump <= TINY ) cycle
                step_jump = max(0., jump - real(NU_LABEL_SMOOTH_STEP_TOL))
                pair_costs(icand,jcand) = step_jump + NU_LABEL_SMOOTH_QUAD_FRAC * step_jump * step_jump
            end do
        end do
    end subroutine set_pair_costs

    ! the mean pair cost of candidates 1 to ncand at voxel (i,j,k) over its neighbours in the support
    subroutine neighborhood_costs( i, j, k, candmap, pair_costs, ncand, costs )
        integer,                     intent(in)    :: i, j, k, ncand
        integer(kind=NU_LABEL_KIND), intent(in)    :: candmap(:,:,:)
        real,                        intent(in)    :: pair_costs(:,:)
        real,                        intent(inout) :: costs(:)
        integer :: ni, nj, nk, degree, label
        costs(:ncand) = 0.
        degree = 0
        do nk = max(1,k-1), min(ldim(3),k+1)
            do nj = max(1,j-1), min(ldim(2),j+1)
                do ni = max(1,i-1), min(ldim(1),i+1)
                    if( ni == i .and. nj == j .and. nk == k ) cycle
                    if( .not. nu_lmask(ni,nj,nk) ) cycle
                    degree = degree + 1
                    label  = int(candmap(ni,nj,nk))
                    costs(:ncand) = costs(:ncand) + pair_costs(:ncand,label)
                end do
            end do
        end do
        if( degree > 0 ) costs(:ncand) = costs(:ncand) / real(degree)
    end subroutine neighborhood_costs

    module integer function nu_label_smooth_color( i, j, k )
        integer, intent(in) :: i, j, k
        nu_label_smooth_color = mod(i,2) + 2 * mod(j,2) + 4 * mod(k,2)
    end function nu_label_smooth_color

    module logical function nu_label_smooth_is_better( e, best_e )
        real, intent(in) :: e, best_e
        real :: tol
        tol = NU_LABEL_SMOOTH_TIE_EPS * max(1., abs(best_e))
        nu_label_smooth_is_better = e < best_e - tol
    end function nu_label_smooth_is_better

    module real function calc_nu_label_smooth_site_energy( candmap, beta )
        integer(kind=NU_LABEL_KIND), intent(in) :: candmap(:,:,:)
        real,                        intent(in) :: beta
        real    :: pair_costs(size(candidate_coords),size(candidate_coords)), costs(size(candidate_coords))
        integer :: i, j, k, imask, label, nvox
        real    :: energy_sum
        calc_nu_label_smooth_site_energy = 0.
        energy_sum = 0.
        nvox = 0
        call set_pair_costs(pair_costs)
        !$omp parallel do schedule(static) default(shared) &
        !$omp private(i,j,k,imask,label,costs) reduction(+:energy_sum,nvox) proc_bind(close)
        do imask = 1, n_nu_mask
            i = nu_mask_vox(1,imask)
            j = nu_mask_vox(2,imask)
            k = nu_mask_vox(3,imask)
            label = int(candmap(i,j,k))
            call neighborhood_costs(i, j, k, candmap, pair_costs, label, costs)
            energy_sum = energy_sum + dmats_mask(imask,label) + beta * costs(label)
            nvox = nvox + 1
        end do
        !$omp end parallel do
        if( nvox > 0 ) calc_nu_label_smooth_site_energy = energy_sum / real(nvox)
    end function calc_nu_label_smooth_site_energy

end submodule simple_nu_filter_potts
