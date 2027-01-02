!@descr: Coupled FLEX solve against a dense double-precision Fourier and conjugate-direction reference
module simple_flex_solve_device_tester
use, intrinsic :: iso_fortran_env,    only: int64, dp=>real64
use simple_flex_solve_device,         only: flex_solve_fit, flex_solve_device, flex_solve_system
use simple_gpu_device,                only: gpu_memory_now
use simple_flex_gpu_pass,             only: flex_gpu_pass
use simple_flex_pca_coupled_op,       only: flex_coupled_op, flex_mstep_outcome_t, test_flex_coupled_operator, test_flex_solve_tables
use simple_test_utils,                only: assert_true
use simple_flex_solve_device_factory, only: test_solve_action
implicit none
private
public :: run_flex_solve_tests, transform

! No-device Release errors on the two reference fixtures, rounded up.
real(dp), parameter :: GRAM_BASE = 1.098764e-2_dp
real(dp), parameter :: CPU_BASE(6) = [2.065931e-7_dp,1.683180e-7_dp,1.704867e-7_dp, &
    &1.705400e-7_dp,3.368504e-7_dp,4.130482e-7_dp]
integer,  parameter :: N = 8, M = 2*N, H = M/2+1, K = 2, NP = 3

contains

    subroutine run_flex_solve_tests( key )
        character(len=*), intent(in) :: key
        type(flex_gpu_pass), target    :: pass
        integer(int64),      parameter :: PEAK = 3583145446_int64, LARGEST = 234291200_int64
        ! The peak with one component per transform, by hand: 55 pairs at 65 x 128 x 128 and at 294320 slots, each
        ! twice, 10 complex right-hand sides, 120 native fields, two half spectra, one lattice and 44 more, and 29 %
        integer(int64), parameter :: SINGLE = 1462169799_int64
        integer(int64) :: need, active, cached
        integer        :: group
        logical        :: fits, ok
        real(dp)       :: host, gpu
        call flex_solve_fit(64,10,294320,PEAK,LARGEST,fits,need,group=group)
        call assert_true(fits .and. need == PEAK .and. group == 10,'FLEX rank ten paired fit solve fits exactly')
        call flex_solve_fit(64,10,294320,PEAK-1,LARGEST,fits,need,group=group)
        call assert_true(fits .and. need < PEAK .and. group == 5,'one byte short of the whole batch halves it')
        call flex_solve_fit(64,10,294320,SINGLE,LARGEST,fits,need,group=group)
        call assert_true(fits .and. need == SINGLE .and. group == 1,'FLEX solve with one component per transform fits exactly')
        call flex_solve_fit(64,10,294320,SINGLE-1,LARGEST,fits,need)
        call assert_true(.not.fits,'FLEX solve one byte short on resident room')
        call flex_solve_fit(64,10,294320,PEAK,LARGEST-1,fits,need)
        call assert_true(.not.fits,'FLEX solve one byte short on the Gram bank')
        call flex_solve_fit(64,huge(1),294320,PEAK,LARGEST,fits,need)
        call assert_true(.not.fits,'FLEX solve index overflow refused')
        ! A single pair of transform workspaces undercounted a rank-three master.
        call flex_solve_fit(64,2,294320,-1_int64,LARGEST,fits,need)
        call assert_true(need > 732430428_int64 .and. need == 817603456_int64,'FLEX solve covers the cached rank two peak')
        call flex_solve_fit(64,3,294320,-1_int64,LARGEST,fits,need)
        call assert_true(need > 730945920_int64 .and. need == 1234262400_int64, &
            &'FLEX solve covers transient allocations at rank three')
        call flex_solve_fit(64,4,294320,-1_int64,LARGEST,fits,need)
        call assert_true(need > 1557725336_int64 .and. need == 1661795584_int64,'FLEX solve covers the cached rank four peak')
        call flex_solve_fit(64,20,294320,8_int64*1024**3,-1_int64,fits,need)
        call assert_true(fits .and. need == 8547256159_int64,'rank twenty solve fits eight GiB of resident room')
        call pass%new(key)
        call test_flex_coupled_operator(32,200,ok,gram_error=host)
        call assert_true(ok,'host fixture including exact nonuniform Gram')
        write(*,'(a,es15.7)') 'FLEX solve host exact Gram error ',host
        if( pass%route%on_gpu() )then
            call test_flex_coupled_operator(32,200,ok,device=pass%solver,gram_error=gpu)
            write(*,'(a,es15.7)') 'FLEX solve GPU exact Gram error ',gpu
            call assert_true(ok .and. gpu <= 2*min(host,GRAM_BASE),'device operator on the exact Gram fixture')
            call check_system(pass%solver)
            write(*,'(a,i0,a,i0)') 'FLEX solve peak ',pass%traffic%peak_bytes(),' bound ',pass%solver%peak_bound
            call assert_true(pass%traffic%peak_bytes()>0 .and. pass%traffic%peak_bytes()<=pass%solver%peak_bound, &
                &'resident solve fits the estimated working set')
            ! Completion of the host copy can precede the allocator's retirement of the command.
            call pass%release
            call gpu_memory_now(need,active,cached)
            call assert_true(active==0_int64,'no live device arrays after the pass releases its buffers')
        else
            call check_system()
        endif
        call pass%kill
    end subroutine run_flex_solve_tests

    subroutine check_system( device )
        use simple_pcg_solver, only: PCG_RESID_REPLACE
        class(flex_solve_device), optional, intent(inout) :: device
        type(flex_coupled_op), target :: op
        type(flex_solve_system)    :: sys
        type(flex_mstep_outcome_t) :: outcome
        complex, allocatable, target :: rhs(:,:)
        real,    allocatable         :: density(:,:), gram(:,:,:,:)
        real,    target              :: probe(N,N,N,K), image(N,N,N,K), pre(N,N,N,K), folded(N,N,N,K)
        real,    target              :: bank(NP,H,M,M), ridge(K,N/2)
        real     :: x(N,N,N,K), two(N,N,N,K), repeat(N,N,N,K)
        real(dp) :: gram_ref(NP,H,M,M), b(N,N,N,K), op_ref(N,N,N,K), pre_ref(N,N,N,K)
        real(dp) :: two_ref(N,N,N,K), ten_ref(N,N,N,K), host(6), gpu(6)
        integer, target :: wrong(K,K)
        integer        :: i,j,l,q,t,plant
        integer(int64) :: need
        logical        :: fits
        real           :: d
        call op%new(N,1.,K)
        call op%set_band(N/2)
        call op%alloc_packed(density)
        call op%alloc_rhs_packed(rhs)
        allocate(op%mask(N,N,N))
        op%l_mask = .true.
        do l=1,N
            do j=1,N
                do i=1,N
                    t = i+N*(j-1+N*(l-1))
                    probe(i,j,l,:) = [sin(.77*t),cos(.15*t)]
                    op%mask(i,j,l) = merge(1.,0.,(i-5)**2+(j-5)**2+(l-5)**2 <= 14)
                end do
            end do
        end do
        do i=1,N/2
            ridge(:,i) = [.1*i,.3*i]
        end do
        call op%set_ridge(ridge)
        do t=1,size(density,2)
            d = 0.7+0.2*cos(.31*t)
            density(:,t) = [d,.14*d,1.2-.4*d]
            if( mod(t,11) == 0 ) density(2:3,t) = 0.
            do q=1,K
                rhs(q,t) = cmplx(sin(.83*q*t),cos(.35*q*t))
            end do
        end do
        call op%finalize(density)
        call test_flex_solve_tables(op,sys,rhs,gram)
        call assert_true(any(sys%slots==0) .and. any(sys%inverse(3,:)==0.),'off-list and unmeasured slots')
        call reference(sys,probe,gram_ref,b,op_ref,pre_ref,two_ref,ten_ref)
        call op%finalize_rhs(rhs,folded)
        call op%apply_operator(probe,image)
        call op%apply_precond(probe,pre)
        bank = gram
        ! Arm 2 transforms both components together. Arm 3 is one byte short of that.
        do i=1,merge(3,1,present(device))
            if( i > 1 )then
                if( i == 3 )then
                    call flex_solve_fit(N,K,size(density,2),-1_int64,-1_int64,fits,need)
                    device%room = need-1
                endif
                call test_flex_solve_tables(op,sys,rhs,gram)
                ! A plain transpose of the symmetric lookup is identical. Exchange two packed labels.
                wrong = reshape([2,1,1,3],[K,K])
                do plant=1,3
                    select case(plant)
                        case(1)
                            sys%pairs => wrong
                        case(2)
                            nullify(sys%mask)
                        case(3)
                            nullify(sys%ridge)
                    end select
                    call device%load(sys)
                    call test_solve_action(device%work,probe,image)
                    call device%finish
                    call assert_true(relative(image,op_ref)>1.e-3_dp,'operator detects pair, support or ridge plant')
                    call test_flex_solve_tables(op,sys,rhs,gram)
                end do
                call device%load(sys)
                call test_solve_action(device%work,probe,image,pre,bank,folded)
                call device%finish
            endif
            do j=2,10,8
                if( i == 1 )then
                    call op%solve(rhs,j,0.,x,outcome)
                else
                    call op%finalize(density,device)
                    call op%solve(rhs,j,0.,x,outcome,device=device)
                endif
                call assert_true(outcome%iteration_count == j,'FLEX fixed iteration count')
                if( j == 2 ) two = x
            end do
            gpu = [relative(bank,gram_ref),relative(folded,b),relative(image,op_ref),relative(pre,pre_ref), &
                &relative(two,two_ref),relative(x,ten_ref)]
            write(*,'(a,i1,6es15.7)') 'FLEX solve relative errors arm ',i,gpu
            if( i > 1 ) call assert_true(device%group == merge(K,1,i==2),'components per transform of the arm')
            if( i == 1 )then
                host = gpu
                call assert_true(all(host>0.d0 .and. host<1.d-4),'FLEX CPU matches dense double solve')
            else
                call assert_true(all(gpu<=2*min(host,CPU_BASE)),'FLEX device within twice host error on all six outputs')
                call op%solve(rhs,10,0.,repeat,outcome,device=device)
                call assert_true(all(transfer(x,[0])==transfer(repeat,[0])),'FLEX repeated solve is byte identical')
            endif
        end do
        if( present(device) )then
            ! Continue past the first replacement so the same step also needs preconditioning, one component at a time.
            call op%finalize(density)
            call op%solve(rhs,PCG_RESID_REPLACE+1,0.,x,outcome)
            call assert_true(outcome%iteration_count == PCG_RESID_REPLACE+1,'host reaches residual replacement')
            call op%finalize(density,device)
            call op%solve(rhs,PCG_RESID_REPLACE+1,0.,repeat,outcome,device=device)
            call assert_true(outcome%iteration_count == PCG_RESID_REPLACE+1,'GPU reaches residual replacement')
            call assert_true(relative(repeat,real(x,dp))<1.e-5_dp,'replacement and preconditioning match host')
            device%room = -1
            call op%finalize(density,device)
            call op%solve(rhs,PCG_RESID_REPLACE+1,0.,repeat,outcome,device=device)
            call assert_true(device%group == K .and. relative(repeat,real(x,dp))<1.e-5_dp,'and with both transformed together')
        endif
        call op%kill
    end subroutine check_system

    real(dp) function relative( actual, expected )
        real,     intent(in) :: actual(:,:,:,:)
        real(dp), intent(in) :: expected(:,:,:,:)
        relative = sqrt(sum((real(actual,dp)-expected)**2)/sum(expected**2))
    end function relative

    ! Full complex DFT by three dense line transforms. No FFT library, half-box
    ! address arithmetic or production transform is used for the reference.
    function transform( a, inverse ) result(out)
        complex(dp), intent(in) :: a(:,:,:)
        logical,     intent(in) :: inverse
        complex(dp) :: out(size(a,1),size(a,2),size(a,3))
        complex(dp) :: basis(size(a,1),size(a,1))
        integer     :: i,j,s
        real(dp)    :: angle
        s = size(a,1)
        angle = merge(2.d0,-2.d0,inverse)*acos(-1.d0)/s
        do j=1,s
            do i=1,s
                basis(i,j) = exp(cmplx(0.d0,angle*(i-1)*(j-1),dp))
            end do
        end do
        if( .not.inverse ) basis = basis/s
        out = a
        do j=1,s
            do i=1,s
                out(:,i,j) = matmul(basis,out(:,i,j))
            end do
        end do
        do j=1,s
            do i=1,s
                out(i,:,j) = matmul(basis,out(i,:,j))
            end do
        end do
        do j=1,s
            do i=1,s
                out(i,j,:) = matmul(basis,out(i,j,:))
            end do
        end do
    end function transform

    subroutine reference( sys, probe, gram, b, op_ref, pre_ref, two, ten )
        type(flex_solve_system), intent(in)  :: sys
        real,                    intent(in)  :: probe(N,N,N,K)
        real(dp),                intent(out) :: gram(NP,H,M,M), b(N,N,N,K), op_ref(N,N,N,K), pre_ref(N,N,N,K)
        real(dp),                intent(out) :: two(N,N,N,K), ten(N,N,N,K)
        real(dp)    :: bank(M,M,M,NP), inv(M,M,M,NP), env(M,M,M), band(N,N,N), ridge(N,N,N,K)
        real(dp)    :: p(N,N,N,K,10), ap(N,N,N,K,10), denom(10), residual(N,N,N,K), a, v(N,N,N)
        complex(dp) :: spectrum(M,M,M), field(M,M,M)
        integer     :: i,j,l,q,t,hx,hy,hz,sh,it
        band = 0.d0
        ridge = 0.d0
        bank = 0.d0
        inv = 0.d0
        do l=0,N-1
            do j=0,N-1
                do i=0,N-1
                    sh = nint(sqrt(real(min(i,N-i)**2+min(j,N-j)**2+min(l,N-l)**2,dp)))
                    if( sh<=N/2 ) band(i+1,j+1,l+1) = 1.d0
                    if( sh>0 .and. sh<=N/2 ) ridge(i+1,j+1,l+1,:) = sys%ridge(:,sh)
                end do
            end do
        end do
        do q=1,K
            spectrum = 0.d0
            do l=0,M-1
                do j=0,M-1
                    do i=0,M-1
                        hx = min(i,M-i)
                        hy = merge(j,modulo(-j,M),i<H)
                        hz = merge(l,modulo(-l,M),i<H)
                        t = sys%slots(hx+1,hy+1,hz+1)
                        env(i+1,j+1,l+1) = real(sys%dep(mod(i+N,M)+1),dp)*sys%dep(mod(j+N,M)+1)*sys%dep(mod(l+N,M)+1)
                        if( t == 0 ) cycle
                        bank(i+1,j+1,l+1,:) = sys%density(:,t)
                        inv(i+1,j+1,l+1,:) = sys%inverse(:,t)
                        spectrum(i+1,j+1,l+1) = merge(sys%rhs(q,t),conjg(sys%rhs(q,t)),i<H)
                    end do
                end do
            end do
            field = transform(spectrum,.true.)
            do l=1,N
                do j=1,N
                    do i=1,N
                        v(i,j,l) = real(field(modulo(i-1-N/2,M)+1,modulo(j-1-N/2,M)+1,modulo(l-1-N/2,M)+1),dp)/sys%crop(i,j,l)
                    end do
                end do
            end do
            b(:,:,:,q) = filter(v,band)*sys%mask
        end do
        do q=1,NP
            field = transform(cmplx(bank(:,:,:,q),0.d0,dp),.true.)
            where( abs(env)>sys%dep_floor )
                field = real(field,dp)/env
            elsewhere
                field = 0.d0
            end where
            bank(:,:,:,q) = real(transform(field,.false.),dp)
            gram(q,:,:,:) = bank(1:H,:,:,q)
        end do
        call product(real(probe,dp),bank,.true.,op_ref)
        call product(real(probe,dp),inv,.false.,pre_ref)
        ! Galerkin projection with full H-orthogonalization, independent of
        ! the production three-term recurrence and its scalar reductions.
        ten = 0.d0
        residual = b
        do it=1,10
            call product(residual,inv,.false.,p(:,:,:,:,it))
            do i=1,it-1
                a = sum(ap(:,:,:,:,i)*p(:,:,:,:,it))/denom(i)
                p(:,:,:,:,it) = p(:,:,:,:,it)-a*p(:,:,:,:,i)
            end do
            call product(p(:,:,:,:,it),bank,.true.,ap(:,:,:,:,it))
            denom(it) = sum(p(:,:,:,:,it)*ap(:,:,:,:,it))
            a = sum(p(:,:,:,:,it)*b)/denom(it)
            ten = ten+a*p(:,:,:,:,it)
            residual = residual-a*ap(:,:,:,:,it)
            if( it == 2 ) two = ten
        end do
    contains
        function filter( x, weights ) result(y)
            real(dp), intent(in) :: x(N,N,N), weights(N,N,N)
            real(dp) :: y(N,N,N)
            y = real(transform(transform(cmplx(x,0.d0,dp),.false.)*weights,.true.),dp)
        end function filter

        subroutine product( x, matrix, normal, y )
            real(dp), intent(in)  :: x(N,N,N,K), matrix(M,M,M,NP)
            logical,  intent(in)  :: normal
            real(dp), intent(out) :: y(N,N,N,K)
            complex(dp) :: padded(M,M,M,K), mixed(M,M,M)
            real(dp)    :: masked(N,N,N,K)
            integer     :: c
            integer, parameter :: LO = N/2+1, HI = N/2+N
            padded = 0.d0
            do c=1,K
                masked(:,:,:,c) = x(:,:,:,c)*sys%mask
                padded(LO:HI,LO:HI,LO:HI,c) = filter(masked(:,:,:,c),band)
                padded(:,:,:,c) = transform(padded(:,:,:,c),.false.)
            end do
            do c=1,K
                mixed = matrix(:,:,:,c)*padded(:,:,:,1)+matrix(:,:,:,c+1)*padded(:,:,:,2)
                mixed = transform(mixed,.true.)
                y(:,:,:,c) = filter(real(mixed(LO:HI,LO:HI,LO:HI),dp),band)*sys%mask
                if( normal ) y(:,:,:,c) = y(:,:,:,c)+sys%lambda(c)*masked(:,:,:,c) &
                    &+sys%mask*filter(masked(:,:,:,c),ridge(:,:,:,c))
            end do
        end subroutine product
    end subroutine reference
end module simple_flex_solve_device_tester
