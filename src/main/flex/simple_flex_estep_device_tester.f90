!@descr: Hybrid E-step on the paired application phantom against independent double gathers
module simple_flex_estep_device_tester
use, intrinsic :: iso_fortran_env,    only: int64, dp=>real64
use simple_flex_pca_application,      only: run_flex_estep_phantom
use simple_flex_gpu_pass,             only: flex_gpu_pass
use simple_flex_estep_device,         only: flex_estep_device, flex_estep_model, flex_estep_batch, flex_estep_fit
use simple_flex_probe_fit,            only: fit_batch, fit_polar_bank_build, fit_estep_former_polar
use simple_flex_solve_device_tester,  only: transform
use simple_flex_insert_device_tester, only: reference_window
use simple_flex_pca_posterior,        only: spd_inv_dp, probe_solve_plain
use simple_builder,                   only: builder
use simple_test_utils,                only: assert_true
implicit none
private
public :: run_flex_estep_tests

! CPU-only Release against the double reference, by paired owner.
real(dp), parameter :: CPU_BASE(6,2) = reshape([ &
    &3.301812d-7,1.378610d-7,8.648043d-8,1.335635d-7,7.178089d-8,3.790129d-8, &
    &3.308767d-7,1.378610d-7,8.373286d-8,1.408881d-7,7.753137d-8,4.054432d-8],[6,2])

type, extends(flex_gpu_pass) :: check_pass
    character(len=4) :: request
  contains
    procedure :: new
end type check_pass

type, extends(flex_estep_device) :: checked_estep
    class(flex_estep_device), allocatable :: backend
    type(flex_estep_model)                :: model(2)
    logical                               :: first = .true.
  contains
    procedure :: load
    procedure :: project
    procedure :: kill
end type checked_estep

contains

    subroutine run_flex_estep_tests( key )
        character(len=*), intent(in) :: key
        class(flex_gpu_pass), allocatable :: checked
        call test_estep_admission()
        allocate(check_pass :: checked)
        select type(checked)
            type is(check_pass)
                checked%request = key
        end select
        call run_flex_estep_phantom(checked)
    end subroutine run_flex_estep_tests

    subroutine test_estep_admission()
        type(flex_gpu_pass) :: pass
        integer(int64)      :: resident, scratch, largest, need
        logical             :: ok
        integer             :: i
        resident=0
        scratch=0
        largest=0
        do i=1,2
            call flex_estep_fit(64,11,1000,368,23,1128,431,500,resident,scratch,largest,ok)
        end do
        call assert_true(ok,'E-step paired rank ten shape')
        call pass%route%new('auto',.true.)
        call pass%route%look(.true.,.true.,.true.,'')
        allocate(checked_estep :: pass%estep)
        need=resident+scratch
        call pass%budget%new(need+954646784_int64+1024_int64**3,largest,1,.false.)
        call pass%admit_estep(ok,need,largest,954646784_int64)
        call assert_true(pass%estep%active,'E-step and both insertion slots fit exactly')
        call pass%admit_estep(ok,need+1,largest,954646784_int64)
        call assert_true(.not.pass%estep%active,'E-step one byte short with insertion')
        call pass%admit_estep(ok,need,largest+1,0_int64)
        call assert_true(.not.pass%estep%active,'E-step single-buffer refusal')
        call flex_estep_fit(256,11,1000,368,23,40000,431,500,resident,scratch,largest,ok)
        call assert_true(.not.ok,'dense sample indices must be exact in float32')
        call pass%kill
    end subroutine test_estep_admission

    subroutine new( self, key )
        class(check_pass), target, intent(inout) :: self
        character(len=*),          intent(in)    :: key
        type(checked_estep), allocatable :: check
        call self%flex_gpu_pass%new(trim(self%request))
        allocate(check)
        call move_alloc(self%estep,check%backend)
        check%resident=.true.
        call move_alloc(check,self%estep)
    end subroutine new

    subroutine load( self, slot, model )
        class(checked_estep),   intent(inout) :: self
        integer,                intent(in)    :: slot
        type(flex_estep_model), intent(in)    :: model
        if( self%first )then
            self%model(slot) = model
            if( allocated(self%backend) )then
                allocate(self%model(slot)%audit_bank(2,size(model%polar,2),size(model%volumes,4),size(model%rotations,2)))
                call self%backend%load(slot,self%model(slot))
            endif
        else if( allocated(self%backend) )then
            call self%backend%load(slot,model)
        endif
    end subroutine load

    subroutine project( self, batch )
        class(checked_estep),    intent(inout) :: self
        class(flex_estep_batch), intent(inout) :: batch
        class(builder), allocatable :: build
        integer :: f, q
        select type(batch)
            type is(fit_batch)
                allocate(build)
                if( self%first .or. .not.allocated(self%backend) )then
                    do f=1,batch%nfits
                        associate(fit=>batch%fits(f),mean=>batch%means(f)%p)
                            call mean%prepare
                            do q=1,fit%model%ncomp
                                call fit%model%basis_vols(q)%prepare
                            end do
                            call fit_polar_bank_build(build,fit,mean,batch%planes(1),1)
                        end associate
                    end do
                endif
                if( allocated(self%backend) ) call self%backend%project(batch)
                if( self%first )then
                    call assert_true(batch%nfits==2,'paired E-step uses both banks')
                    do f=1,batch%nfits
                        call compare(batch,self%model(f),f)
                    end do
                    self%first=.false.
                endif
                if( .not.allocated(self%backend) ) call batch%project_host
            class default
                call assert_true(.false.,'expected a fit batch')
        end select
    end subroutine project

    subroutine kill( self )
        class(checked_estep), intent(inout) :: self
        integer :: f
        if( self%resident ) call assert_true(.not.self%first,'checked both E-step owners')
        self%resident = .false.
        if( allocated(self%backend) )then
            call self%backend%kill
            deallocate(self%backend)
        endif
        do f=1,2
            if( associated(self%model(f)%audit_bank) ) deallocate(self%model(f)%audit_bank)
            self%model(f)=flex_estep_model()
        end do
        self%first=.true.
    end subroutine kill

    ! Full spectrum, with the centre of the input at the FFT origin.
    subroutine spectra( model, cube )
        type(flex_estep_model),   intent(in)  :: model
        complex(dp), allocatable, intent(out) :: cube(:,:,:,:)
        integer :: n, m, i, j, k, q
        n=size(model%volumes,1)
        m=2*n
        allocate(cube(m,m,m,size(model%volumes,4)),source=(0.d0,0.d0))
        do q=1,size(cube,4)
            do k=1,n
                do j=1,n
                    do i=1,n
                        cube(1+modulo(i-1-n/2,m),1+modulo(j-1-n/2,m),1+modulo(k-1-n/2,m),q)= &
                            &real(model%volumes(i,j,k,q),dp)/model%window(i,j,k)
                    end do
                end do
            end do
            cube(:,:,:,q)=8.d0*transform(cube(:,:,:,q),.false.)
        end do
    end subroutine spectra

    function gather( cube, point ) result(v)
        complex(dp), intent(in) :: cube(:,:,:,:)
        real(dp),    intent(in) :: point(3)
        complex(dp) :: v(size(cube,4))
        integer     :: centre(3), pos(3), i, j, k
        real(dp)    :: w(3,3)
        centre=nint(2*point)
        do i=1,3
            w(:,i)=reference_window(2*point(i)-centre(i))
        end do
        v=0
        do k=1,3
            do j=1,3
                do i=1,3
                    pos=1+modulo(centre+[i,j,k]-2,size(cube,1))
                    v=v+w(i,1)*w(j,2)*w(k,3)*cube(pos(1),pos(2),pos(3),:)
                end do
            end do
        end do
    end function gather

    subroutine sample_plane( batch, i, point, y, tf )
        type(fit_batch), intent(in)  :: batch
        integer,         intent(in)  :: i
        complex(dp),     intent(in)  :: point
        complex(dp),     intent(out) :: y, tf
        integer     :: h, k, x, z, cx, cz
        real(dp)    :: wx(3), wz(3), weight
        complex(dp) :: value, tr
        cx=nint(real(point,dp))
        cz=nint(aimag(point))
        wx=reference_window(real(point,dp)-cx)
        wz=reference_window(aimag(point)-cz)
        y=0
        tf=0
        associate(p=>batch%planes(i))
            do z=1,3
                do x=1,3
                    h=cx+x-2
                    k=cz+z-2
                    weight=wx(x)*wz(z)
                    if( k>0 ) h=-h
                    if( h<lbound(p%cmplx_plane,1) .or. h>ubound(p%cmplx_plane,1) .or. -abs(k)<lbound(p%cmplx_plane,2) ) cycle
                    value=p%cmplx_plane(h,-abs(k))
                    tr=p%transfer_plane(h,-abs(k))
                    if( k>0 )then
                        value=conjg(value)
                        tr=conjg(tr)
                    endif
                    y=y+weight*value
                    tf=tf+weight*tr
                end do
            end do
        end associate
    end subroutine sample_plane

    ! A symmetric augmented Gram, with the data column last. Use the original
    ! volume and plane coordinates, independent of device spans and addresses.
    subroutine compare( batch, model, f )
        type(fit_batch),        intent(inout) :: batch
        type(flex_estep_model), intent(in)    :: model
        integer,                intent(in)    :: f
        complex(dp), allocatable :: cube(:,:,:,:), bank(:,:), v(:)
        real(dp),    allocatable :: ref(:,:), cpu(:,:), gpu(:,:), ring(:,:), boundary(:,:), wrong(:,:), inv(:,:), expected(:)
        real(dp)    :: err(6,3), plants(3), a, b0, mm, av, dz, dc, rot(3,3), point(3), pw, scale, lda, quad, maxima(2)
        complex(dp) :: y, tf, angle, xy, bad_y, bad_tf
        integer     :: i, j, q, r, h, k, d, row, l, ir, t, c, bad, ip, n
        logical     :: device, ok
        call spectra(model,cube)
        device=associated(model%audit_bank)
        err=0
        plants=0
        bad=0
        maxima=0
        associate(fit=>batch%fits(f),b=>batch%fits(f)%estep,g=>batch%fits(f)%estep%pg_es,rows=>batch%rows(f))
            c=fit%model%ncomp+1
            n=size(rows%index)
            call assert_true(n==100 .and. b%l_pol_hyb,'both phantom owners exercise the hybrid boundary')
            allocate(bank(c,g%nsamp),v(c),ref(c,c+1),cpu(c,c+1),gpu(c,c+1),ring(c,c+1),boundary(c,c+1), &
                &wrong(c,c+1),inv(c-1,c-1),expected(c-1))
            do ip=1,n
                i=rows%index(ip)
                row=batch%row(i)
                d=b%dir_es(row)
                rot=b%rmatb_es(:,:,d)
                angle=cmplx(b%cae(row),-b%sae(row),dp)
                do j=1,g%nsamp
                    point=real(g%rad(j),dp)*(g%cs(j)*rot(1,:)-g%sn(j)*rot(2,:))
                    bank(:,j)=sqrt(real(g%wq(j),dp))*gather(cube,point)
                    do q=1,c
                        err(1,1)=err(1,1)+abs(bank(q,j))**2
                        err(1,2)=err(1,2)+abs(bank(q,j)-cmplx(b%UsallE(2*j-1,q-1,d),b%UsallE(2*j,q-1,d),dp))**2
                        if( device ) err(1,3)=err(1,3)+abs(bank(q,j)-cmplx(model%audit_bank(1,j,q,d),model%audit_bank(2,j,q,d),dp))**2
                    end do
                end do
                ref=0
                wrong=0
                do ir=1,g%nk
                    ring=0
                    pw=0
                    do j=g%rbeg(ir),g%rend(ir)
                        xy=real(g%rad(j),dp)*cmplx(g%cs(j),-g%sn(j),dp)
                        call sample_plane(batch,i,xy*angle,y,tf)
                        call sample_plane(batch,i,xy*conjg(angle),bad_y,bad_tf)
                        pw=pw+abs(tf)**2
                        scale=sqrt(real(g%wq(j),dp))
                        v=bank(:,j)
                        do q=1,c
                            ring(:,q)=ring(:,q)+real(conjg(v)*v(q),dp)
                        end do
                        ring(:,c+1)=ring(:,c+1)+scale*real(conjg(tf*v)*y,dp)
                        wrong(:,c+1)=wrong(:,c+1)+scale*real(conjg(bad_tf*v)*bad_y,dp)
                    end do
                    ring(:,:c)=ring(:,:c)*(pw/(g%rend(ir)-g%rbeg(ir)+1))
                    ref=ref+ring
                    if( ir==1 ) plants(2)=plants(2)+sum(ring**2)
                end do
                plants(1)=plants(1)+sum((ref(:,c+1)-wrong(:,c+1))**2)
                rot=batch%poses(i)%get_mat()
                boundary=0
                do k=-b%rhyb_es,0
                    do h=-b%rhyb_es,merge(0,b%rhyb_es,k==0)
                        l=nint(sqrt(real(h*h+k*k,dp)))
                        if( l>b%rhyb_es ) cycle
                        point=h*rot(1,:)+k*rot(2,:)
                        v=gather(cube,point)*cmplx(batch%planes(i)%transfer_plane(h,k),kind=dp)
                        y=batch%planes(i)%cmplx_plane(h,k)
                        do q=1,c
                            ring(:,q)=real(conjg(v)*v(q),dp)
                        end do
                        ring(:,c+1)=real(conjg(v)*y,dp)
                        ref=ref+ring
                        if( l==b%rhyb_es ) boundary=boundary+ring
                    end do
                end do
                plants(3)=plants(3)+sum(boundary**2)
                call fit_estep_former_polar(fit,batch%means(f)%p,batch%poses(i),batch%planes(i),row,1,a,mm,b0)
                cpu(1,1)=mm
                cpu(1,c+1)=b0
                cpu(2:,1)=fit%iter%cth(:,1)
                cpu(1,2:c)=cpu(2:,1)
                cpu(2:,2:c)=fit%iter%Gth(:,:,1)
                cpu(2:,c+1)=fit%iter%bth(:,1)
                gpu=cpu
                if( device )then
                    t=0
                    do r=1,c
                        do q=1,r
                            t=t+1
                            gpu(q,r)=sum(real(rows%partial(t,:,ip),dp))
                            gpu(r,q)=gpu(q,r)
                        end do
                    end do
                    gpu(:,c+1)=sum(real(rows%partial(t+1:,:,ip),dp),dim=2)
                endif
                err(2:,1)=err(2:,1)+norms(ref)
                err(2:,2)=err(2:,2)+norms(cpu-ref)
                err(2:,3)=err(2:,3)+norms(gpu-ref)
                av=max(.1d0,min(5.d0,ref(1,c+1)/max(1.d-10,ref(1,1))))
                ring(2:,2:c)=av**2*ref(2:,2:c)/fit%model%sig2
                do q=2,c
                    ring(q,q)=ring(q,q)+fit%iter%prior(q-1)
                end do
                call spd_inv_dp(ring(2:,2:c),inv,c-1)
                expected=matmul(inv,(av*ref(2:,c+1)-av**2*ref(2:,1))/fit%model%sig2)
                if( device )then
                    dz=maxval([(abs(expected(q)-fit%iter%zbatch(q,i))/sqrt(inv(q,q)),q=1,c-1)])
                    dc=abs(av-rows%contrast(ip))/av
                else
                    call probe_solve_plain(fit,1,a,lda,ok,quad)
                    if( .not.ok ) bad=bad+1
                    dz=maxval([(abs(expected(q)-fit%iter%zth(q,1))/sqrt(inv(q,q)),q=1,c-1)])
                    dc=abs(av-a)/av
                endif
                maxima=max(maxima,[dz,dc])
                if( .not.(dz<=.1d0 .and. dc<=1.d-3) ) bad=bad+1
            end do
            call assert_true(bad<=int(.001d0*n),'posterior means and contrast within consumer bounds')
        end associate
        write(*,'(a,i0,2es16.8,i6)') 'FLEX E-step max posterior, contrast and failures ',f,maxima,bad
        plants=sqrt(plants/sum(err(2:,1)))
        err(:,2)=sqrt(err(:,2)/err(:,1))
        err(:,3)=sqrt(err(:,3)/err(:,1))
        write(*,'(a,i0,6es16.8)') 'FLEX E-step CPU ',f,err(:,2)
        write(*,'(a,i0,3es16.8)') 'FLEX E-step sign, omitted ring, doubled boundary ',f,plants
        call assert_true(all(err(:,2)>0.d0 .and. err(:,2)<1.d-3),'independent double bank and statistics')
        call assert_true(all(plants>2*maxval(err(:,2))),'sign, ring omission and double boundary fail the bound')
        if( device )then
            write(*,'(a,i0,6es16.8)') 'FLEX E-step GPU ',f,err(:,3)
            call assert_true(all(err(:,3)<=2*min(err(:,2),CPU_BASE(:,f))),'E-step bank, G, b, c, mean power and mean product')
        endif
    contains
        function norms( x ) result(values)
            real(dp), intent(in) :: x(:,:)
            real(dp) :: values(5)
            values=[sum(x(2:,2:c)**2),sum(x(2:,c+1)**2),sum(x(2:,1)**2),x(1,1)**2,x(1,c+1)**2]
        end function norms
    end subroutine compare
end module simple_flex_estep_device_tester
