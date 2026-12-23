!@descr: FLEX polar banks, hybrid sufficient statistics and resident insertion residuals
module simple_flex_estep_device_mlx
use, intrinsic :: iso_fortran_env, only: int64, real64
use omp_lib,                       only: omp_get_wtime
use simple_flex_estep_device,      only: flex_estep_device, flex_estep_batch, flex_estep_model, flex_estep_rows
use simple_defs,                   only: KB_BETA_KB15_A2, KBWINSZ, OSMPL_PAD_FAC, PI, TINY
use simple_gpu_budget,             only: gpu_budget
use simple_gpu_array_mlx,          only: hold_array
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_VOLUMES, GPU_SENT_VARIATES, GPU_SENT_REFS, &
    &GPU_SENT_PTCLS, GPU_FETCHED_ESTEP, GPU_FETCHED_BANKS
use simple_gpu_kernel_text,        only: GPU_KERNEL_PLAIN
use simple_error,                  only: simple_exception
use mlxf,                          only: mlx_array, mlx_custom_kernel, mlx_custom_kernel_spec, mlx_from, mlx_to, mlx_eval, &
    &mlx_default_device, MLX_DEVICES, MLX_DTYPES, &
    &mlx_last_error, mlx_reset_peak_memory, mlx_peak_memory, mlx_active_memory, mlx_cache_memory, reshape
implicit none
private
#include "simple_local_flags.inc"
public :: flex_estep_device_mlx

integer,          parameter :: GATHER=1, GRAM=2, POLAR=3, STATS=4, RESIDUAL=5, TRANSFORM=6
character(len=1), parameter :: NL = achar(10)

! Normalized three-tap Kaiser-Bessel window. The I0 series uses beta squared
! over four for width 3 and oversampling 2. Common normalization cancels.
character(len=*), parameter :: WINDOW_SRC = &
    &'int lo[3]; float w[3][3];'//NL// &
    &'for(int a=0; a<axes; ++a) {'//NL// &
    &'  lo[a]=int(K_ROUND(loc[a]))-1;'//NL// &
    &'  float s=0;'//NL// &
    &'  for(int j=0; j<3; ++j) {'//NL// &
    &'    const float x=float(lo[a])-loc[a]+float(j);'//NL// &
    &'    const float q=x*(2.0f/3.0f), u=10.517297f*(1.0f-q*q);'//NL// &
    &'    float v=1.0f;'//NL// &
    &'    for(int b=14; b>=1; --b) v=1.0f+v*(u/float(b*b));'//NL// &
    &'    w[a][j]=K_ABS(x)>1.5f?0.0f:v;'//NL// &
    &'    s+=w[a][j];'//NL// &
    &'  }'//NL// &
    &'  for(int j=0; j<3; ++j) w[a][j]/=s;'//NL// &
    &'}'//NL
character(len=*), parameter :: PAIR_SRC = &
    &'int r=0, q=p;'//NL// &
    &'while(q>r) { q-=r+1; ++r; }'//NL

! Padded, centred real transform. Each pass visits only the nonzero
! native interval, using tabulated phases rounded once to float32.
character(len=*), parameter :: TRANSFORM_SRC = &
    &'const int id=int(thread_position_in_grid.x);'//NL// &
    &'const int n=dims[0], step=dims[1], size_k=dims[2];'//NL// &
    &'if(id>=dims[3]) return;'//NL// &
    &'const int k=(id/step)%size_k, first=id%step+(id/(step*size_k))*step*n;'//NL// &
    &'float re[4]={0,0,0,0}, im[4]={0,0,0,0};'//NL// &
    &'for(int j=0; j<n; ++j) {'//NL// &
    &'  const int idx=first+j*step, t=2*(k*n+j), l=j%4;'//NL// &
    &'  const float a=step==1?field[idx]:field[2*idx], b=step==1?0.0f:field[2*idx+1];'//NL// &
    &'  re[l]+=a*phase[t]-b*phase[t+1];'//NL// &
    &'  im[l]+=b*phase[t]+a*phase[t+1];'//NL// &
    &'}'//NL// &
    &'out[2*id]=(re[0]+re[1])+(re[2]+re[3]);'//NL// &
    &'out[2*id+1]=(im[0]+im[1])+(im[2]+im[3]);'//NL

character(len=*), parameter :: GATHER_SRC = &
    &'const int id = int(thread_position_in_grid.x);'//NL// &
    &'const int m = dims[0], c = dims[1], n = dims[2], inner = dims[3], polar = dims[4];'//NL// &
    &'if (id >= n*dims[5]) return;'//NL// &
    &'const int j = id%n, d = id/n, pt = (polar ? 4 : 3)*j;'//NL// &
    &'const int stride = n+(c-1)*inner, base = d*stride+j;'//NL// &
    &'if (!polar && points[pt+2] == 0.0f) { out[2*base]=0; out[2*base+1]=0; return; }'//NL// &
    &'const int r = (polar ? 6 : 10)*d;'//NL// &
    &'const float h = polar ? points[pt]*points[pt+1] : points[pt];'//NL// &
    &'const float k = polar ? -points[pt]*points[pt+2] : points[pt+1];'//NL// &
    &'const float scale = polar ? points[pt+3] : 1.0f;'//NL// &
    &'float loc[3];'//NL// &
    &'for (int a=0; a<3; ++a) loc[a]=2.0f*(h*rot[r+2*a]+k*rot[r+2*a+1]);'//NL// &
    &'const int axes=3;'//NL// &
    &WINDOW_SRC// &
    &'const int nc = j < inner ? c : 1, vol=(m/2+1)*m*m;'//NL// &
    &'for (int q=0; q<nc; ++q) {'//NL// &
    &'  float re=0, im=0;'//NL// &
    &'  for (int l=0; l<3; ++l) for (int b=0; b<3; ++b) {'//NL// &
    &'    const float yz=w[1][b]*w[2][l];'//NL// &
    &'    for (int a=0; a<3; ++a) {'//NL// &
    &'      int x=lo[0]+a, y=lo[1]+b, z=lo[2]+l;'//NL// &
    &'      const int neg=x<0;'//NL// &
    &'      if (neg) { x=-x; y=-y; z=-z; }'//NL// &
    &'      if (x>m/2) { x=m-x; y=-y; z=-z; }'//NL// &
    &'      const int ix=x+(m/2+1)*((y<0?y+m:y)+m*(z<0?z+m:z))+vol*q;'//NL// &
    &'      const float wt=w[0][a]*yz;'//NL// &
    &'      re+=wt*spectrum[2*ix];'//NL// &
    &'      im+=(neg != (K_ABS(float(lo[0]+a))>float(m/2)) ? -wt : wt)*spectrum[2*ix+1];'//NL// &
    &'    }'//NL// &
    &'  }'//NL// &
    &'  const int index=2*(base+(q==0?0:n+(q-1)*inner));'//NL// &
    &'  out[index]=scale*re;'//NL// &
    &'  out[index+1]=scale*im;'//NL// &
    &'}'//NL

character(len=*), parameter :: GRAM_SRC = &
    &'const int id=int(thread_position_in_grid.x);'//NL// &
    &'const int c=dims[1], ns=dims[2], low=dims[3], nr=dims[4], pairs=c*(c+1)/2;'//NL// &
    &'if(id>=pairs*nr*dims[5]) return;'//NL// &
    &'const int p=id%pairs, ring=(id/pairs)%nr, d=id/(pairs*nr);'//NL// &
    &PAIR_SRC// &
    &'float total=0;'//NL// &
    &'for(int j=spans[2*(low+ring)]; j<spans[2*(low+ring)+1]; ++j) {'//NL// &
    &'  const int x=2*(j+ns*(q+c*d)), y=2*(j+ns*(r+c*d));'//NL// &
    &'  total+=bank[x]*bank[y]+bank[x+1]*bank[y+1];'//NL// &
    &'}'//NL// &
    &'out[id]=total;'//NL

character(len=*), parameter :: POLAR_SRC = &
    &'const int id=int(thread_position_in_grid.x);'//NL// &
    &'const int ns=dims[2], n=dims[5], width=dims[6], hlo=dims[7], klo=dims[8], area=dims[9];'//NL// &
    &'if (id>=ns*n) return;'//NL// &
    &'const int i=id/ns, p=4*(id%ns);'//NL// &
    &'const float ca=rot[10*i+6], sa=rot[10*i+7];'//NL// &
    &'float loc[2];'//NL// &
    &'loc[0]=points[p]*(points[p+1]*ca-points[p+2]*sa);'//NL// &
    &'loc[1]=-points[p]*(points[p+2]*ca+points[p+1]*sa);'//NL// &
    &'const int axes=2;'//NL// &
    &WINDOW_SRC// &
    &'float yr=0, yi=0, tr=0, ti=0;'//NL// &
    &'for(int b=0;b<3;++b) for(int a=0;a<3;++a) {'//NL// &
    &'  int h=lo[0]+a, k=lo[1]+b;'//NL// &
    &'  const bool rev=k>0;'//NL// &
    &'  if(rev) { h=-h; k=-k; }'//NL// &
    &'  if(h<hlo || h>=hlo+width || k<klo) continue;'//NL// &
    &'  const int ix=5*(h-hlo+width*(k-klo)+area*i);'//NL// &
    &'  const float v=w[0][a]*w[1][b], u=rev?-v:v;'//NL// &
    &'  yr+=v*obs[ix]; yi+=u*obs[ix+1];'//NL// &
    &'  tr+=v*obs[ix+2]; ti+=u*obs[ix+3];'//NL// &
    &'}'//NL// &
    &'out[3*id]=points[p+3]*(tr*yr+ti*yi);'//NL// &
    &'out[3*id+1]=points[p+3]*(tr*yi-ti*yr);'//NL// &
    &'out[3*id+2]=tr*tr+ti*ti;'//NL

character(len=*), parameter :: STATS_SRC = &
    &'const int id=int(thread_position_in_grid.x);'//NL// &
    &'const int c=dims[1], ns=dims[2], low=dims[3], nr=dims[4], rings=low+nr;'//NL// &
    &'const int pairs=c*(c+1)/2, width=pairs+c, area=dims[9], inner=dims[10];'//NL// &
    &'if(id>=width*rings*dims[5]) return;'//NL// &
    &'const int p=id%width, ring=(id/width)%rings, i=id/(width*rings);'//NL// &
    &'const int beg=spans[2*ring], end=spans[2*ring+1];'//NL// &
    &PAIR_SRC// &
    &'const bool data=p>=pairs;'//NL// &
    &'if(data) q=p-pairs;'//NL// &
    &'float total=0;'//NL// &
    &'if(ring<low) {'//NL// &
    &'  for(int j=beg;j<end;++j) {'//NL// &
    &'    const int t=5*(int(disc[3*j+2])-1+i*area);'//NL// &
    &'    const float tr=obs[t+2], ti=obs[t+3];'//NL// &
    &'    const int ix=j+i*(area+(c-1)*inner);'//NL// &
    &'    const int x=2*(ix+(q==0?0:area+(q-1)*inner));'//NL// &
    &'    const int y=2*(ix+(r==0?0:area+(r-1)*inner));'//NL// &
    &'    const float ar=tr*exact[x]-ti*exact[x+1], ai=tr*exact[x+1]+ti*exact[x];'//NL// &
    &'    const float br=data?obs[t]:tr*exact[y]-ti*exact[y+1];'//NL// &
    &'    const float bi=data?obs[t+1]:tr*exact[y+1]+ti*exact[y];'//NL// &
    &'    total+=ar*br+ai*bi;'//NL// &
    &'  }'//NL// &
    &'} else {'//NL// &
    &'  const int d=int(rot[10*i+8]);'//NL// &
    &'  if(data) {'//NL// &
    &'    for(int j=beg;j<end;++j) {'//NL// &
    &'      const int x=2*(j+ns*(q+c*d)), t=3*(j+i*ns);'//NL// &
    &'      total+=bank[x]*sampled[t]+bank[x+1]*sampled[t+1];'//NL// &
    &'    }'//NL// &
    &'  } else {'//NL// &
    &'    for(int j=beg;j<end;++j) total+=sampled[3*(j+i*ns)+2];'//NL// &
    &'    total=gram[p+pairs*(ring-low+nr*d)]*(total/float(end-beg));'//NL// &
    &'  }'//NL// &
    &'}'//NL// &
    &'out[id]=total;'//NL

character(len=*), parameter :: RESIDUAL_SRC = &
    &'const int id=int(thread_position_in_grid.x);'//NL// &
    &'const int area=dims[9], inner=dims[10], c=dims[1];'//NL// &
    &'if(id>=area*dims[5]) return;'//NL// &
    &'const int i=id/area, j=lookup[id%area]-1, t=5*id;'//NL// &
    &'float yr=obs[t], yi=obs[t+1];'//NL// &
    &'const float tr=obs[t+2], ti=obs[t+3];'//NL// &
    &'if(j>=0) {'//NL// &
    &'  const int x=2*(j+i*(area+(c-1)*inner));'//NL// &
    &'  yr-=contrast[i]*(tr*exact[x]-ti*exact[x+1]);'//NL// &
    &'  yi-=contrast[i]*(tr*exact[x+1]+ti*exact[x]);'//NL// &
    &'}'//NL// &
    &'float re=tr*yr+ti*yi, im=tr*yi-ti*yr;'//NL// &
    &'if(K_ABS(re)+K_ABS(im)<=1.e-10f) { re=0; im=0; }'//NL// &
    &'out[4*id]=rot[10*i+9];'//NL// &
    &'out[4*id+1]=obs[t+4]<=1.e-10f?0:obs[t+4];'//NL// &
    &'out[4*id+2]=4.0f*re;'//NL// &
    &'out[4*id+3]=4.0f*im;'//NL

type :: bank_storage
    type(mlx_array) :: spectrum, points, disc, lookup, spans, bank, gram
    integer         :: dims(11)
end type bank_storage

type, extends(flex_estep_device) :: flex_estep_device_mlx
    private
    type(gpu_traffic), pointer :: traffic => null()
    type(bank_storage)         :: model(2)
  contains
    procedure :: new
    procedure :: load
    procedure :: project
    procedure :: kill
end type flex_estep_device_mlx

contains

    subroutine new( self, budget, traffic, status, message )
        class(flex_estep_device_mlx),   intent(inout) :: self
        type(gpu_budget),  target,      intent(inout) :: budget
        type(gpu_traffic), target,      intent(inout) :: traffic
        integer,                        intent(out)   :: status
        character(len=:),  allocatable, intent(out)   :: message
        call self%kill
        call traffic%called(1)
        status = 1
        ! Three taps and a doubled lattice determine both the indexing and
        ! the normalized I0 series. Check the specialization before admission.
        message = 'unsupported FLEX E-step window, padding or zero threshold'
        if( OSMPL_PAD_FAC /= 2 .or. KBWINSZ /= 1.5 .or. KB_BETA_KB15_A2 /= PI*sqrt(4.2625) .or. TINY /= 1.e-10 ) return
        message = 'FLEX E-step requires a GPU session'
        if( mlx_default_device() /= MLX_DEVICES%gpu ) return
        self%traffic => traffic
        self%resident = .true.
        status = 0
        message = ''
    end subroutine new

    subroutine launch( self, which, inputs, extent, count, output )
        class(flex_estep_device_mlx), intent(inout) :: self
        integer,                      intent(in)    :: which, extent(:), count
        type(mlx_array),              intent(in)    :: inputs(:)
        type(mlx_array),              intent(inout) :: output
        type(mlx_custom_kernel_spec) :: s
        type(mlx_custom_kernel)      :: kernel
        type(mlx_array), allocatable :: result(:)
        integer :: st
        s = mlx_custom_kernel_spec()
        s%grid = [256*((count+255)/256),1,1]
        s%threadgroup = [256,1,1]
        s%output_shapes = extent
        s%output_ranks = [size(extent)]
        s%output_dtypes = [MLX_DTYPES%float32]
        s%header = GPU_KERNEL_PLAIN
        s%output_names = [character(len=3) :: 'out']
        select case(which)
            case(TRANSFORM)
                s%name = 'simple_flex_transform'
                s%source = TRANSFORM_SRC
                s%cuda_source = TRANSFORM_SRC
                s%input_names = [character(len=5) :: 'field','phase','dims']
                call kernel%new(s,status=st)
            case(GATHER)
                s%name = 'simple_flex_gather'
                s%source = GATHER_SRC
                s%cuda_source = GATHER_SRC
                s%input_names = [character(len=8) :: 'spectrum','points','rot','dims']
                call kernel%new(s,status=st)
            case(GRAM)
                s%name = 'simple_flex_gram'
                s%source = GRAM_SRC
                s%cuda_source = GRAM_SRC
                s%input_names = [character(len=8) :: 'bank','spans','dims']
                call kernel%new(s,status=st)
            case(POLAR)
                s%name = 'simple_flex_polar'
                s%source = POLAR_SRC
                s%cuda_source = POLAR_SRC
                s%input_names = [character(len=8) :: 'obs','rot','points','dims']
                call kernel%new(s,status=st)
            case(STATS)
                s%name = 'simple_flex_stats'
                s%source = STATS_SRC
                s%cuda_source = STATS_SRC
                s%input_names = [character(len=8) :: 'obs','rot','sampled','bank','gram','exact','disc','spans','dims']
                call kernel%new(s,status=st)
            case(RESIDUAL)
                s%name = 'simple_flex_residual'
                s%source = RESIDUAL_SRC
                s%cuda_source = RESIDUAL_SRC
                s%input_names = [character(len=8) :: 'obs','rot','exact','contrast','lookup','dims']
                call kernel%new(s,status=st)
            case default
                THROW_HARD('unknown FLEX E-step kernel')
        end select
        if( st /= 0 ) THROW_HARD('FLEX E-step kernel: '//mlx_last_error())
        call kernel%apply(inputs,result,st)
        if( st /= 0 ) THROW_HARD('FLEX E-step apply: '//mlx_last_error())
        call self%traffic%called(2)
        output = result(1)
        call result(1)%kill()
        call kernel%kill()
    end subroutine launch

    subroutine evaluate( self, fields )
        class(flex_estep_device_mlx), intent(inout) :: self
        type(mlx_array),              intent(in)    :: fields(:)
        integer      :: st
        real(real64) :: start
        start = omp_get_wtime()
        call mlx_eval(fields,status=st)
        if( st /= 0 ) THROW_HARD('FLEX E-step evaluation: '//mlx_last_error())
        call self%traffic%add_wait(omp_get_wtime()-start)
        call self%traffic%called(1)
        self%measured_peak = max(self%measured_peak,mlx_peak_memory())
        call self%traffic%note_memory(self%measured_peak,mlx_active_memory(),cache=mlx_cache_memory())
    end subroutine evaluate

    subroutine transform_model( self, vol, n, c, spectrum )
        class(flex_estep_device_mlx), intent(inout) :: self
        type(mlx_array),              intent(in)    :: vol
        integer,                      intent(in)    :: n, c
        type(mlx_array),              intent(inout) :: spectrum
        real, allocatable :: table(:,:,:)
        real(real64)    :: angle, start
        type(mlx_array) :: phase, dims, x, y
        integer         :: j, k, count
        allocate(table(2,n,2*n))
        do k=0,2*n-1
            do j=0,n-1
                angle = -acos(-1.d0)*k*(j-n/2)/n
                table(:,j+1,k+1) = real([cos(angle),sin(angle)]/n)
            end do
        end do
        start = omp_get_wtime()
        phase = mlx_from(table)
        call self%traffic%add_copies(omp_get_wtime()-start)
        call self%traffic%add_sent(GPU_SENT_REFS,4_int64*(size(table)+12))
        call self%traffic%called(4)
        count = (n+1)*n*n*c
        dims = mlx_from([n,1,n+1,count])
        call launch(self,TRANSFORM,[vol,phase,dims],[2,count],count,x)
        dims = mlx_from([n,n+1,2*n,2*count])
        call launch(self,TRANSFORM,[x,phase,dims],[2,2*count],2*count,y)
        dims = mlx_from([n,(n+1)*2*n,2*n,4*count])
        call launch(self,TRANSFORM,[y,phase,dims],[2,4*count],4*count,spectrum)
    end subroutine transform_model

    subroutine load( self, slot, model )
        class(flex_estep_device_mlx), intent(inout) :: self
        integer,                      intent(in)    :: slot
        type(flex_estep_model),       intent(in)    :: model
        type(mlx_array) :: vol, dep, rot, gd, dims
        integer         :: n, c, ns, nd, nr, a, p, st
        real(real64)    :: start
        if( slot==1 )then
            self%seconds = 0.d0
            self%measured_peak = 0
            call mlx_reset_peak_memory()
            call self%traffic%called(1)
        endif
        associate(b=>self%model(slot))
            n = size(model%volumes,1)
            c = size(model%volumes,4)
            ns = size(model%polar,2)
            nd = size(model%rotations,2)
            nr = size(model%spans,2)-model%low
            a = size(model%lookup)
            p = c*(c+1)/2
            start = omp_get_wtime()
            vol = mlx_from(model%volumes)
            dep = reshape(mlx_from(model%window),[n,n,n,1])
            rot = mlx_from(model%rotations)
            b%points = mlx_from(model%polar)
            b%disc = mlx_from(model%disc)
            b%lookup = mlx_from(model%lookup)
            b%spans = mlx_from(model%spans)
            gd = mlx_from([2*n,c,ns,ns,1,nd])
            b%dims = [2*n,c,ns,model%low,nr,nd,model%width,model%hlo,model%klo,a,model%inner]
            dims = mlx_from(b%dims)
            call self%traffic%add_copies(omp_get_wtime()-start)
            call self%traffic%called(9)
            call self%traffic%add_sent(GPU_SENT_VOLUMES,4_int64*(c+1)*n**3)
            call self%traffic%add_sent(GPU_SENT_REFS,4_int64*(6*nd+4*ns+4*a+size(model%spans)+17))
            call transform_model(self,vol/dep,n,c,b%spectrum)
            call launch(self,GATHER,[b%spectrum,b%points,rot,gd],[2,ns,c,nd],ns*nd,b%bank)
            call launch(self,GRAM,[b%bank,b%spans,dims],[p,nr,nd],p*nr*nd,b%gram)
            call evaluate(self,[b%bank,b%gram,b%spectrum])
            if( associated(model%audit_bank) )then
                call mlx_to(model%audit_bank,b%bank,status=st)
                if( st/=0 ) THROW_HARD('FLEX bank check: '//mlx_last_error())
                call self%traffic%called(1)
                call self%traffic%add_fetched(GPU_FETCHED_BANKS,4_int64*size(model%audit_bank))
            endif
        end associate
    end subroutine load

    subroutine project( self, batch )
        class(flex_estep_device_mlx), intent(inout) :: self
        class(flex_estep_batch),      intent(inout) :: batch
        integer :: f, n
        do f=1,batch%nfits
            n = size(batch%rows(f)%index)
            if( n>0 ) call form(self,batch,f,n)
            if( batch%last ) call release(self%model(f))
        end do
    end subroutine project

    subroutine form( self, batch, f, n )
        class(flex_estep_device_mlx), intent(inout) :: self
        class(flex_estep_batch),      intent(inout) :: batch
        integer,                      intent(in)    :: f, n
        type(mlx_array) :: obs, rot, sampled, exact, stats_dev, res, contrast, dims, gd
        integer         :: c, ns, a, inner, nc, nr, st
        real(real64)    :: start
        associate(b=>self%model(f), rows=>batch%rows(f))
            c = b%dims(2)
            ns = b%dims(3)
            nr = b%dims(4)+b%dims(5)
            b%dims(6) = n
            a = b%dims(10)
            inner = b%dims(11)
            nc = c*(c+1)/2+c
            start = omp_get_wtime()
            obs = mlx_from(rows%planes)
            rot = mlx_from(rows%pose)
            gd = mlx_from([b%dims(1),c,a,inner,0,n])
            dims = mlx_from(b%dims)
            call self%traffic%add_copies(omp_get_wtime()-start)
            call self%traffic%called(4)
            call self%traffic%add_sent(GPU_SENT_PTCLS,4_int64*size(rows%planes))
            call self%traffic%add_sent(GPU_SENT_VARIATES,4_int64*(10*n+17))
            start = omp_get_wtime()
            call launch(self,GATHER,[b%spectrum,b%disc,rot,gd],[2,a+(c-1)*inner,n],a*n,exact)
            call evaluate(self,[exact])
            self%seconds(1) = self%seconds(1)+omp_get_wtime()-start
            start = omp_get_wtime()
            call launch(self,POLAR,[obs,rot,b%points,dims],[3,ns,n],ns*n,sampled)
            call evaluate(self,[sampled])
            self%seconds(2) = self%seconds(2)+omp_get_wtime()-start
            start = omp_get_wtime()
            call launch(self,STATS,[obs,rot,sampled,b%bank,b%gram,exact,b%disc,b%spans,dims], &
                &[nc,nr,n],nc*nr*n,stats_dev)
            call evaluate(self,[stats_dev])
            self%seconds(3) = self%seconds(3)+omp_get_wtime()-start
            allocate(rows%partial(nc,nr,n))
            start = omp_get_wtime()
            call mlx_to(rows%partial,stats_dev,status=st)
            if( st /= 0 ) THROW_HARD('FLEX statistics: '//mlx_last_error())
            call self%traffic%add_copies(omp_get_wtime()-start)
            call self%traffic%add_fetched(GPU_FETCHED_ESTEP,4_int64*size(rows%partial))
            call self%traffic%called(1)
        end associate
        start = omp_get_wtime()
        call batch%posterior(f)
        self%seconds(4) = self%seconds(4)+omp_get_wtime()-start
        associate(rows=>batch%rows(f),aobs=>self%model(f)%lookup)
            if( .not.rows%keep ) return
            start = omp_get_wtime()
            contrast = mlx_from(rows%contrast)
            call self%traffic%add_copies(omp_get_wtime()-start)
            call self%traffic%called(1)
            call self%traffic%add_sent(GPU_SENT_VARIATES,4_int64*n)
            call launch(self,RESIDUAL,[obs,rot,exact,contrast,aobs,dims],[4,a,n],a*n,res)
            call evaluate(self,[res])
            call hold_array(rows%residual,res,n,16_int64*a*n)
            self%seconds(5) = self%seconds(5)+omp_get_wtime()-start
        end associate
    end subroutine form

    subroutine release( b )
        type(bank_storage), intent(inout) :: b
        call b%spectrum%kill()
        call b%points%kill()
        call b%disc%kill()
        call b%lookup%kill()
        call b%spans%kill()
        call b%bank%kill()
        call b%gram%kill()
    end subroutine release

    subroutine kill( self )
        class(flex_estep_device_mlx), intent(inout) :: self
        integer :: f
        do f=1,size(self%model)
            call release(self%model(f))
        end do
        nullify(self%traffic)
        self%active = .false.
        self%resident = .false.
        self%peak_bound = 0
        self%measured_peak = 0
    end subroutine kill
end module simple_flex_estep_device_mlx
