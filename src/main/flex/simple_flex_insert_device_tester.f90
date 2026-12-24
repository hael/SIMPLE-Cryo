!@descr: Exercise FLEX insertion and ordered packed sums through production fit sessions
module simple_flex_insert_device_tester
use, intrinsic :: iso_fortran_env, only: int64
!$ use omp_lib,                    only: omp_get_max_threads, omp_set_num_threads
use simple_flex_gpu_pass,          only: flex_gpu_pass
use simple_flex_pca_coupled_op,    only: test_flex_packed_map, test_flex_gather_adjoint
use simple_core_module_api,        only: dp, ori, fplane_type, logfhandle
use simple_flex_insert_device,     only: flex_insert_device, flex_insert_fit, flex_insert_tile, flex_insert_source
use simple_flex_pca_mstep,         only: flex_fit_mstep
use simple_builder,                only: builder
use simple_test_utils,             only: assert_true
implicit none
private
public :: run_flex_insert_tests, host_tile_insert, reference_window

type, extends(flex_insert_device) :: host_tile_insert
    real, allocatable :: sums(:,:)
  contains
    procedure :: add
    procedure :: fetch
    procedure :: kill
end type host_tile_insert

contains

    ! Consume the public tile without access to poses, planes or the host scatter.
    subroutine add( self, tile )
        class(host_tile_insert), intent(inout) :: self
        type(flex_insert_tile),  intent(in)    :: tile
        integer :: i, t, p, j, q, np, width
        real    :: w
        np = tile%npairs
        width = size(tile%scales,1)
        if( .not. allocated(self%sums) ) allocate(self%sums(width,size(tile%offsets)-1),source=0.)
        do i = 1, size(self%sums,2)
            do t = tile%offsets(i)+1, tile%offsets(i+1)
                p = 1+int(tile%taps(1,t))
                j = 1+int(tile%samples(1,p))
                w = tile%taps(2,t)
                self%sums(:np,i) = self%sums(:np,i)+(w*tile%samples(2,p))*tile%scales(:np,j)
                do q = np+1, width, 2
                    self%sums(q:q+1,i) = self%sums(q:q+1,i)+w*(tile%samples(3:4,p)*tile%scales(q:q+1,j))
                end do
            end do
        end do
    end subroutine add

    subroutine fetch( self, source )
        class(host_tile_insert),   intent(inout) :: self
        class(flex_insert_source), intent(inout) :: source
        if( .not. allocated(self%sums) ) return
        call source%add_packed(self%sums)
        deallocate(self%sums)
    end subroutine fetch

    subroutine kill( self )
        class(host_tile_insert), intent(inout) :: self
        if( allocated(self%sums) ) deallocate(self%sums)
    end subroutine kill

    subroutine run_flex_insert_tests( key )
        character(len=*), intent(in) :: key
        type(flex_gpu_pass), target :: pass
        integer        :: box
        logical        :: checks(4)
        logical        :: fits
        integer(int64) :: need
        integer(int64), parameter :: PEAK = 954646784_int64, LARGEST = 176592000_int64
        call flex_insert_fit(75,588640,524288,14155776,500,PEAK,LARGEST,fits,need)
        call assert_true(fits .and. need == PEAK,'FLEX two full tiles and ping-pong sums fit exactly')
        call flex_insert_fit(75,588640,524288,14155776,500,PEAK-1,LARGEST,fits,need)
        call assert_true(.not.fits,'FLEX one byte short on resident room')
        call flex_insert_fit(75,588640,524288,14155776,500,PEAK,LARGEST-1,fits,need)
        call assert_true(.not.fits,'FLEX one byte short on a packed buffer')
        call flex_insert_fit(huge(1),2,1,1,1,PEAK,LARGEST,fits,need)
        call assert_true(.not.fits,'FLEX launch index overflow')
        if( key == 'yes' )then
            call pass%new_worker(1,LARGEST,PEAK+LARGEST)
            call assert_true(allocated(pass%estep) .and. .not.allocated(pass%solver),'strict worker has no solver')
            call assert_true(allocated(pass%insertion(1)%device) .and. allocated(pass%insertion(2)%device), &
                &'strict worker opens both insertion slots')
            call assert_true(pass%budget%cache_bytes() <= LARGEST .and. pass%worker_room <= PEAK+LARGEST, &
                &'worker honours JOB limits')
        else
            call pass%new(key)
        endif
        if( .not. allocated(pass%insertion(1)%device) )then
            allocate(host_tile_insert :: pass%insertion(1)%device, pass%insertion(2)%device)
        endif
        do box = 32, 64, 32
            call test_flex_insert_sums(box,'c1',pass%insertion(1)%device)
            call test_flex_insert_sums(box,'d2',pass%insertion(2)%device)
            call test_flex_gather_adjoint(box,checks,deposit)
            call assert_true(all(checks),'FLEX device adjoint, conjugation plant and model gathers')
        end do
        call pass%kill
    contains

        subroutine deposit( box, poses, planes, packed )
            integer,              intent(in)    :: box
            type(ori),            intent(inout) :: poses(:)
            type(fplane_type),    intent(inout) :: planes(:)
            complex, allocatable, intent(out)   :: packed(:,:)
            class(builder), allocatable :: build
            type(flex_fit_mstep) :: sys
            real(dp)             :: z(1,size(poses)), density(1,1,size(poses))
            logical              :: valid(size(poses))
            allocate(build)
            call build%pgrpsyms%new('c1')
            call new_system(sys,box,1)
            sys%insertion => pass%insertion(1)%device
            z = 1._dp
            density = 1._dp
            valid = .true.
            call sys%accumulate_batch(build,poses,planes,z,density,valid,.not.valid,size(poses))
            call sys%reduce_local
            call move_alloc(sys%rpk_e,packed)
            call sys%kill
            call build%pgrpsyms%kill
        end subroutine deposit
    end subroutine run_flex_insert_tests

    subroutine new_system( sys, box, rank )
        type(flex_fit_mstep), intent(inout) :: sys
        integer,              intent(in)    :: box, rank
        call sys%pcg%new(box,1.,rank)
        call sys%pcg%set_band(sys%pcg%Rnat)
        call sys%pcg%alloc_packed(sys%kpk_e)
        call sys%pcg%alloc_packed(sys%kpk_o)
        call sys%pcg%alloc_rhs_packed(sys%rpk_e)
        call sys%pcg%alloc_rhs_packed(sys%rpk_o)
    end subroutine new_system

    subroutine test_flex_insert_sums( box, group, device )
        integer,                           intent(in)    :: box
        character(len=*),                  intent(in)    :: group
        class(flex_insert_device), target, intent(inout) :: device
        integer,        parameter   :: NPL = 7, CLEAN = 0, DROP_OP = 1, DROP_CONJ = 2, SWAP_HALVES = 3
        class(builder), allocatable :: build
        type(flex_fit_mstep) :: sys
        type(ori)            :: poses(NPL)
        type(fplane_type)    :: planes(NPL)
        real(dp), allocatable :: z(:,:), density(:,:,:)
        real(dp) :: host(4), err(4)
        logical  :: even(NPL), odd(NPL)
        integer  :: i, r, h, k, q, j, nc, plant
        integer, allocatable :: bits(:), map(:,:,:)
        !$ integer :: team
        allocate(build)
        call build%pgrpsyms%new(group)
        nc = merge(10,3,box == 32)
        call new_system(sys,box,nc)
        call test_flex_packed_map(sys%pcg,map)
        r = sys%pcg%Rnat
        allocate(z(nc,NPL),density(nc,nc,NPL))
        do i = 1, NPL
            even(i) = mod(i,2) == 0
            odd(i) = .not. even(i) .and. i /= 5
            call poses(i)%new(.false.)
            call poses(i)%set_euler(real(i-1)*[17.21,21.17,31.18])
            allocate(planes(i)%cmplx_plane(-r:r,-r:0),planes(i)%ctfsq_plane(-r:r,-r:0),planes(i)%transfer_plane(-r:r,-r:0))
            planes(i)%frlims = 0
            planes(i)%frlims(1,:) = [-2*r,2*r]
            planes(i)%frlims(2,:) = [-2*r,2*r]
            planes(i)%nyq = 2*r
            if( i == 4 ) planes(i)%nyq = r+1
            if( i == 6 ) planes(i)%frlims(1,:) = [-r+1,r-1]
            do k = -r, 0
                do h = -r, r
                    planes(i)%cmplx_plane(h,k) = cmplx(cos(real(h+2*k+i)),sin(real(2*h-k-i)))
                    planes(i)%transfer_plane(h,k) = cmplx(0.71+0.02*i,0.01*(h-k))
                    planes(i)%ctfsq_plane(h,k) = abs(planes(i)%transfer_plane(h,k))**2
                end do
            end do
            planes(i)%ctfsq_plane(1,0) = 0.
            planes(i)%cmplx_plane(0,-1) = (0.,0.)
            do q = 1, nc
                z(q,i) = cos(0.71_dp*q*i)
            end do
            do j = 1, nc
                density(:,j,i) = z(:,i)*z(j,i)
                density(j,j,i) = density(j,j,i)+0.3_dp
            end do
        end do
        call run_batch(NPL)
        call compare_reference(CLEAN,host)
        write(logfhandle,'(a,i3,1x,a,4es17.9)') 'FLEX insert host ',box,group,host
        call assert_true(all(host > 0._dp .and. host < 1.e-4_dp),'FLEX host against double scatter')
        ! Release CPU errors, by Gram even/odd and RHS even/odd. Keep a better
        ! local host's tighter limit. A worse host cannot move the baseline.
        if( box == 32 )then
            if( group == 'c1' )then
                host = min(host,[6.45100136d-7,6.57465260d-7,7.39448092d-7,7.05613821d-7])
            else
                host = min(host,[5.53701897d-7,4.64790223d-7,7.30398793d-7,6.92805083d-7])
            endif
        else
            if( group == 'c1' )then
                host = min(host,[1.21371630d-6,1.38546649d-6,1.41628543d-6,1.47744214d-6])
            else
                host = min(host,[1.11726543d-6,1.07361878d-6,1.42576544d-6,1.50178852d-6])
            endif
        endif
        sys%insertion => device
        call run_batch(NPL)
        call compare_reference(CLEAN,err)
        write(logfhandle,'(a,i3,1x,a,4es17.9)') 'FLEX insert device ',box,group,err
        call assert_true(all(err <= 2*host),'FLEX device within twice host error for both Gram and RHS halves')
        do plant = DROP_OP, SWAP_HALVES
            if( plant == DROP_OP .and. group == 'c1' ) cycle
            call compare_reference(plant,err)
            write(logfhandle,'(a,i2,4es12.4)') 'FLEX insert planted error ',plant,err
            call assert_true(any(err > 2*host),'FLEX detects omitted operator, missing conjugate or swapped halves')
        end do
        bits = packed_bits()
        !$ team = omp_get_max_threads()
        !$ call omp_set_num_threads(merge(1,4,team > 1))
        call run_batch(2)
        !$ call omp_set_num_threads(team)
        call assert_true(all(bits == packed_bits()),'FLEX different batch sizes give identical packed bytes')
        call run_batch(NPL)
        call assert_true(all(bits == packed_bits()),'FLEX repeat gives identical packed bytes')
        ! Two independent packed contributions in part order, before the host solve.
        call run_batch(4,split=.true.)
        call compare_reference(CLEAN,err)
        call assert_true(all(err <= 2*host),'two packed contributions against double scatter')
        call run_batch(NPL)
        call seed_sums
        bits = packed_bits()
        call run_batch(NPL,.true.)
        call assert_true(all(bits == packed_bits()),'FLEX fetch adds to existing packed sums for both halves')
        call sys%kill
        call build%pgrpsyms%kill
        do i = 1, NPL
            call poses(i)%kill
        end do

    contains

        subroutine seed_sums
            sys%kpk_e = sys%kpk_e+1.
            sys%kpk_o = sys%kpk_o-2.
            sys%rpk_e = sys%rpk_e+(1.,-2.)
            sys%rpk_o = sys%rpk_o+(-2.,3.)
        end subroutine seed_sums

        subroutine run_batch( step, seeded, split )
            logical, optional, intent(in) :: seeded, split
            integer,           intent(in) :: step
            integer :: lo, hi
            sys%kpk_e = 0.
            sys%kpk_o = 0.
            sys%rpk_e = (0.,0.)
            sys%rpk_o = (0.,0.)
            if( present(seeded) ) call seed_sums
            do lo = 1, NPL, step
                hi = min(NPL,lo+step-1)
                call sys%accumulate_batch(build,poses(lo:hi),planes(lo:hi),z(:,lo:hi),density(:,:,lo:hi), &
                    &even(lo:hi),odd(lo:hi),hi-lo+1)
                if( present(split) .and. hi < NPL ) call sys%reduce_local
            end do
            call sys%reduce_local
        end subroutine run_batch

        function packed_bits() result(words)
            integer, allocatable :: words(:)
            words = [transfer(sys%kpk_e,[0]),transfer(sys%kpk_o,[0]),transfer(sys%rpk_e,[0]),transfer(sys%rpk_o,[0])]
        end function packed_bits

        ! Direct double scatter. Compute the period and physical address independently
        ! of the expanded list, wrap table and fold. Only the packed layout is shared.
        subroutine compare_reference( fault, errors )
            integer,  intent(in)  :: fault
            real(dp), intent(out) :: errors(4)
            real(dp),    allocatable :: gram(:,:,:)
            complex(dp), allocatable :: rhs(:,:,:)
            type(ori)   :: mate
            real(dp)    :: rot(3,3), loc(3), w(3,3), val, d(nc*(nc+1)/2)
            complex(dp) :: datum
            integer     :: ip, half, isym, ns, x, y, a, b, c, ix, iy, iz, center(3), addr(3), ps, band, u, v, m, t
            logical     :: rim
            associate( op => sys%pcg )
                allocate(gram(op%get_npairs(),op%get_npk(),2),source=0._dp)
                allocate(rhs(nc,op%get_npk(),2),source=(0._dp,0._dp))
                ns = build%pgrpsyms%get_nsym()
                if( fault == DROP_OP ) ns = ns-1
                rim = .false.
                do ip = 1, NPL
                    if( .not. (even(ip) .or. odd(ip)) ) cycle
                    half = merge(1,2,even(ip))
                    if( fault == SWAP_HALVES ) half = 3-half
                    band = min(r,planes(ip)%nyq/2)
                    t = 0
                    do v = 1, nc
                        do u = 1, v
                            t = t+1
                            d(t) = density(u,v,ip)
                        end do
                    end do
                    do isym = 1, ns
                        if( isym == 1 )then
                            rot = real(poses(ip)%get_mat(),dp)
                        else
                            call build%pgrpsyms%apply(poses(ip),isym,mate)
                            rot = real(mate%get_mat(),dp)
                        endif
                        do x = -r, r
                            if( 2*x < planes(ip)%frlims(1,1) .or. 2*x > planes(ip)%frlims(1,2) ) cycle
                            do y = -r, r
                                if( x*x+y*y > min(op%sqlp,band*(band+1)) ) cycle
                                ix = merge(-x,x,y > 0)
                                iy = -abs(y)
                                datum = conjg(cmplx(planes(ip)%transfer_plane(ix,iy),kind=dp))* &
                                    &cmplx(planes(ip)%cmplx_plane(ix,iy),kind=dp)
                                if( y > 0 .and. fault /= DROP_CONJ ) datum = conjg(datum)
                                loc = 2._dp*(x*rot(1,:)+y*rot(2,:))
                                center = nint(loc)
                                do m = 1, 3
                                    w(:,m) = reference_window(loc(m)-center(m))
                                end do
                                do c = 1, 3
                                    do b = 1, 3
                                        do a = 1, 3
                                            addr = center+[a,b,c]-2
                                            if( any(abs(addr) > box) ) rim = .true.
                                            iz = modulo(addr(1),2*box)
                                            if( iz > box ) cycle
                                            ps = map(iz+1,modulo(addr(2),2*box)+1,modulo(addr(3),2*box)+1)
                                            if( ps == 0 ) cycle
                                            val = w(a,1)*w(b,2)*w(c,3)
                                            gram(:,ps,half) = gram(:,ps,half)+val*planes(ip)%ctfsq_plane(ix,iy)*d
                                            rhs(:,ps,half) = rhs(:,ps,half)+4._dp*val*datum*z(:,ip)
                                        end do
                                    end do
                                end do
                            end do
                        end do
                    end do
                end do
                call mate%kill
                call assert_true(rim,'FLEX fixture reaches beyond the period box')
                errors(1) = sqrt(sum((sys%kpk_e-gram(:,:,1))**2)/sum(gram(:,:,1)**2))
                errors(2) = sqrt(sum((sys%kpk_o-gram(:,:,2))**2)/sum(gram(:,:,2)**2))
                errors(3) = sqrt(sum(abs(sys%rpk_e-rhs(:,:,1))**2)/sum(abs(rhs(:,:,1))**2))
                errors(4) = sqrt(sum(abs(sys%rpk_o-rhs(:,:,2))**2)/sum(abs(rhs(:,:,2))**2))
            end associate
        end subroutine compare_reference

    end subroutine test_flex_insert_sums

    ! Modified Bessel I0 from its converged series for width three and oversampling two.
    pure function reference_window( delta ) result(w)
        real(dp), intent(in) :: delta
        real(dp), parameter :: BETA2 = acos(-1._dp)**2*(9._dp*1.5_dp**2/4._dp-0.8_dp)
        real(dp) :: w(3), term(3), arg(3)
        integer  :: t
        arg = 0.25_dp*BETA2*(1._dp-(([-1._dp,0._dp,1._dp]-delta)/1.5_dp)**2)
        term = 1._dp
        w = term
        do t = 1, 32
            term = term*arg/real(t*t,dp)
            w = w+term
        end do
        w = w/sum(w)
    end function reference_window

end module simple_flex_insert_device_tester
