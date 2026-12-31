!@descr: ridge skeleton of a density map, scoring each voxel by the directions along which it is a local maximum
module simple_map_ridges
implicit none

public :: map_ridges, NRIDGE_DIRS
private

! one direction of each pair of opposite neighbours in the 3x3x3 box
integer, parameter :: NRIDGE_DIRS = 13
integer, parameter :: DIRS(3,NRIDGE_DIRS) = reshape([ &
    &1,0,0,   0,1,0,   0,0,1,   &
    &1,1,0,   1,-1,0,  1,0,1,   &
    &1,0,-1,  0,1,1,   0,1,-1,  &
    &1,1,1,   1,1,-1,  1,-1,1,  &
    &1,-1,-1], [3,NRIDGE_DIRS])

contains

    ! scores(i,j,k) counts the directions (0 to 13) along which rmat(i,j,k) exceeds both neighbours.
    ! Border voxels score 0, and so do voxels below level when it is given.
    subroutine map_ridges( rmat, scores, level )
        real,           intent(in)  :: rmat(:,:,:)
        real,           intent(out) :: scores(:,:,:)
        real, optional, intent(in)  :: level
        real    :: val, lower
        integer :: i, j, k, idir, di, dj, dk, nmax
        lower = -huge(lower)
        if( present(level) ) lower = level
        !$omp parallel do collapse(3) default(shared) private(i,j,k,idir,di,dj,dk,val,nmax) &
        !$omp schedule(static) proc_bind(close)
        do k = 1, size(rmat,3)
            do j = 1, size(rmat,2)
                do i = 1, size(rmat,1)
                    scores(i,j,k) = 0.
                    if( i == 1 .or. i == size(rmat,1) ) cycle
                    if( j == 1 .or. j == size(rmat,2) ) cycle
                    if( k == 1 .or. k == size(rmat,3) ) cycle
                    val = rmat(i,j,k)
                    if( val < lower ) cycle
                    nmax = 0
                    do idir = 1, NRIDGE_DIRS
                        di = DIRS(1,idir)
                        dj = DIRS(2,idir)
                        dk = DIRS(3,idir)
                        if( val > rmat(i+di,j+dj,k+dk) .and. val > rmat(i-di,j-dj,k-dk) ) nmax = nmax + 1
                    end do
                    scores(i,j,k) = real(nmax)
                end do
            end do
        end do
        !$omp end parallel do
    end subroutine map_ridges

end module simple_map_ridges
