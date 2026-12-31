!@descr: core fft routines as well as fused optimized operations involving ffts
submodule (simple_image) simple_image_fft
implicit none
#include "simple_local_flags.inc"

contains

    !===========================
    ! Core FFT routines
    !===========================

    module subroutine fwd_ft(self)
        class(image), intent(inout) :: self
        real    :: rn
        integer :: k
        if( self%ft ) return
        call self%shift_phorig
        call execute_r2c(self)
        ! now scale the values so that a ifft() of the output yields the
        ! original image back following FFTW
        rn = real(product(self%ldim))
        if( self%wthreads )then
            ! an explicit loop: gfortran may run a workshare construct on one thread
            !$omp parallel do default(shared) private(k) schedule(static) proc_bind(close)
            do k = 1, self%array_shape(3)
                self%cmat(:,:,k) = self%cmat(:,:,k)/rn
            end do
            !$omp end parallel do
        else
            self%cmat = self%cmat/rn
        endif
        self%ft = .true.
    end subroutine fwd_ft

    module subroutine bwd_ft( self )
        class(image), intent(inout) :: self
        if( self%ft )then
            call execute_c2r(self)
            self%ft = .false.
            call self%zero_padding
            call self%shift_phorig
        endif
    end subroutine bwd_ft

    module subroutine fft_noshift( self )
        class(image), intent(inout) :: self
        if( self%ft ) return
        call execute_r2c(self)
        self%cmat = self%cmat/real(product(self%ldim))
        self%ft = .true.
    end subroutine fft_noshift

    ! The half spectra of a stack of 2D images held as one array, the image index last: each as fft_noshift
    ! leaves an image (origin at the first pixel, divided by the pixel count). One plan, made here, runs every
    ! image on one thread, so the bits do not depend on the team; call it outside a parallel region
    module subroutine fft_noshift_stack( rstack, cstack )
        real(kind=c_float),            contiguous, intent(inout) :: rstack(:,:,:)
        complex(kind=c_float_complex), contiguous, intent(out)   :: cstack(:,:,:)
        type(c_ptr) :: plan
        real        :: rn
        integer     :: i, nx, ny
        nx = size(rstack,1)
        ny = size(rstack,2)
        if( size(cstack,1) /= nx/2+1 .or. size(cstack,2) /= ny .or. size(cstack,3) /= size(rstack,3) )then
            THROW_HARD('the half spectra do not match the stack; fft_noshift_stack')
        endif
        if( size(rstack,3) == 0 ) return
        !$omp critical
        plan = fftwf_plan_dft_r2c_2d(ny, nx, rstack, cstack, ior(FFTW_ESTIMATE, FFTW_UNALIGNED))
        !$omp end critical
        rn = real(nx*ny)
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i = 1, size(rstack,3)
            call fftwf_execute_dft_r2c(plan, rstack(:,:,i), cstack(:,:,i))
            cstack(:,:,i) = cstack(:,:,i)/rn
        end do
        !$omp end parallel do
        !$omp critical
        call fftwf_destroy_plan(plan)
        !$omp end critical
    end subroutine fft_noshift_stack

    ! The half spectra of 2D images of one size, padded on the high side with their mean to the size padded and cropped
    ! in Fourier space to cstack's size, as fft and clip leave an image: the origin at the padded centre pixel, over its
    ! pixel count. The bits depend neither on the team nor on the batch. Even sizes; call it outside a parallel region
    module subroutine fft_crop_frames( frames, padded, cstack )
        class(image),                              intent(in)  :: frames(:)
        integer,                                   intent(in)  :: padded(2)
        complex(kind=c_float_complex), contiguous, intent(out) :: cstack(:,:,:)
        integer,                       parameter           :: NCOLS = 16 ! columns a thread gathers, transforms and stores together
        complex(kind=c_float_complex), allocatable         :: rows(:,:,:), tail(:)
        real,                          allocatable         :: fill(:)
        complex(kind=c_float_complex), pointer, contiguous :: crow(:,:), ccol(:,:,:), ccol_out(:,:,:)
        real(kind=c_float),            pointer, contiguous :: rrow(:,:)
        type(c_ptr) :: rowin, rowout, colbuf, plan_row, plan_col
        real        :: rn, sgn
        integer     :: i, j, h, h0, b, nb, k, kin, kout, ithr, nthr, nx, ny, nxc, nyc, nhc, nrow, nxin, nyin, nlead
        if( size(cstack,3) /= size(frames) ) THROW_HARD('one half spectrum an image; fft_crop_frames')
        if( size(frames) == 0 ) return
        nxin = frames(1)%ldim(1)
        nyin = frames(1)%ldim(2)
        if( padded(1) < nxin .or. padded(2) < nyin ) THROW_HARD('the padded size is smaller than the images; fft_crop_frames')
        nx  = padded(1)
        ny  = padded(2)
        nhc = size(cstack,1)
        nyc = size(cstack,2)
        nxc = 2*(nhc-1)
        do i = 1,size(frames)
            if( frames(i)%ft .or. frames(i)%ldim(1) /= nxin .or. frames(i)%ldim(2) /= nyin .or. frames(i)%ldim(3) /= 1 )then
                THROW_HARD('2D images of one size in real space; fft_crop_frames')
            endif
        end do
        if( mod(nx,2) /= 0 .or. mod(ny,2) /= 0 .or. mod(nyc,2) /= 0 ) THROW_HARD('odd image dimensions; fft_crop_frames')
        if( nxc > nx .or. nyc > ny ) THROW_HARD('the cropped grid is larger than the images; fft_crop_frames')
        nthr = omp_get_max_threads()
        ! The images are read once, where they are, and no padded image is made. The kept components of their
        ! own rows wait between the two passes; an image's mean is known after the first
        allocate(rows(nhc,nyin,size(frames)), fill(size(frames)), tail(nhc))
        fill = 0.
        ! A row is transformed out of place: in place the transform may take a buffer of its own every time it
        ! runs, and a team then waits on the allocator. A thread's two buffers are an even count of complex numbers
        ! long, so that every thread's are aligned as the first's
        nrow = 2*((nx/2+1)/2 + 1)
        ! A column's buffer is a cache line longer than the column: the columns a thread holds together would
        ! else lie a power of two apart where the size is one, and share the cache's sets
        nlead = ny + 8
        !$omp critical
        rowin  = fftwf_alloc_complex(int(nrow,c_size_t)*int(nthr,c_size_t))
        rowout = fftwf_alloc_complex(int(nrow,c_size_t)*int(nthr,c_size_t))
        colbuf = fftwf_alloc_complex(int(nlead,c_size_t)*int(NCOLS,c_size_t)*int(nthr,c_size_t))
        call c_f_pointer(rowin,  rrow, [2*nrow,nthr])
        call c_f_pointer(rowout, crow, [nrow,nthr])
        call c_f_pointer(colbuf, ccol, [nlead,NCOLS,nthr])
        ! the columns are transformed in place: a second view of the buffer for the transform's output
        call c_f_pointer(colbuf, ccol_out, [nlead,NCOLS,nthr])
        plan_row = fftwf_plan_dft_r2c_1d(nx, rrow, crow, FFTW_ESTIMATE)
        plan_col = fftwf_plan_dft_1d(ny, ccol, ccol_out, FFTW_FORWARD, FFTW_ESTIMATE)
        !$omp end critical
        rn = real(nx)*real(ny)
        if( nx > nxin )then
            ! the kept components of a row that is one in its tail and zero before it
            rrow(:nxin,1)     = 0.
            rrow(nxin+1:nx,1) = 1.
            call fftwf_execute_dft_r2c(plan_row, rrow(:,1), crow(:,1))
            tail = crow(:nhc,1)
        endif
        ! Two loops over all the images, not two an image: a loop ends with its slowest thread. A thread transforms
        ! whole rows and whole columns on one thread's plans
        !$omp parallel default(shared) private(i,j,h,h0,b,nb,k,kin,kout,ithr,sgn) proc_bind(close)
        ithr = omp_get_thread_num() + 1
        !$omp do collapse(2) schedule(static)
        do i = 1,size(frames)
            do j = 1,nyin
                rrow(:nxin,ithr)     = frames(i)%rmat(:nxin,j,1)
                rrow(nxin+1:nx,ithr) = 0.
                call fftwf_execute_dft_r2c(plan_row, rrow(:,ithr), crow(:,ithr))
                rows(:,j,i) = crow(:nhc,ithr)
            end do
        end do
        !$omp end do
        !$omp single
        if( nx > nxin .or. ny > nyin )then
            ! a row's zero frequency is its sum; the rows are added in their order, the same under any team
            do i = 1,size(frames)
                fill(i) = real(sum(real(rows(1,:,i),dp)) / (real(nxin,dp)*real(nyin,dp)))
            end do
        endif
        !$omp end single
        ! NCOLS columns at a time; the origin moves to the centre pixel with the sign of h + k
        !$omp do collapse(2) schedule(static)
        do i = 1,size(frames)
            do h0 = 1,nhc,NCOLS
                nb = min(NCOLS, nhc - h0 + 1)
                do j = 1,nyin
                    ccol(j,:nb,ithr) = rows(h0:h0+nb-1,j,i)
                end do
                if( nx > nxin )then
                    ! the tail of every row holds the mean
                    do b = 1,nb
                        ccol(:nyin,b,ithr) = ccol(:nyin,b,ithr) + fill(i)*tail(h0+b-1)
                    end do
                endif
                if( ny > nyin )then
                    ! an added row holds the mean throughout: its transform is its zero frequency alone
                    ccol(nyin+1:ny,:nb,ithr) = cmplx(0.,0.)
                    if( h0 == 1 ) ccol(nyin+1:ny,1,ithr) = cmplx(fill(i)*real(nx), 0.)
                endif
                do b = 1,nb
                    call fftwf_execute_dft(plan_col, ccol(:,b,ithr), ccol_out(:,b,ithr))
                end do
                do k = -nyc/2,nyc/2-1
                    kin  = spectrum_row(k, ny)
                    kout = spectrum_row(k, nyc)
                    do b = 1,nb
                        h   = h0 + b - 2
                        sgn = real(1 - 2*mod(h + abs(k), 2))
                        cstack(h0+b-1,kout,i) = sgn*ccol(kin,b,ithr)/rn
                    end do
                end do
            end do
        end do
        !$omp end do
        !$omp end parallel
        !$omp critical
        call fftwf_destroy_plan(plan_row)
        call fftwf_destroy_plan(plan_col)
        call fftwf_free(rowin)
        call fftwf_free(rowout)
        call fftwf_free(colbuf)
        !$omp end critical
    end subroutine fft_crop_frames

    ! The real images of a stack of half spectra, origin at the first pixel and not scaled, as ifft leaves an
    ! image before it moves the origin. Only the images that are live are transformed, and their spectra are
    ! destroyed; the others are left as they are. Call it outside a parallel region
    module subroutine ifft_noshift_stack( cstack, rstack, live )
        complex(kind=c_float_complex), contiguous, intent(inout) :: cstack(:,:,:)
        real(kind=c_float),            contiguous, intent(inout) :: rstack(:,:,:)
        logical,                                   intent(in)    :: live(:)
        type(c_ptr) :: plan
        integer     :: i, nx, ny
        nx = size(rstack,1)
        ny = size(rstack,2)
        if( size(cstack,1) /= nx/2+1 .or. size(cstack,2) /= ny .or. size(cstack,3) /= size(rstack,3) )then
            THROW_HARD('the half spectra do not match the stack; ifft_noshift_stack')
        endif
        if( size(live) /= size(rstack,3) ) THROW_HARD('one flag an image; ifft_noshift_stack')
        if( size(rstack,3) == 0 ) return
        !$omp critical
        plan = fftwf_plan_dft_c2r_2d(ny, nx, cstack, rstack, ior(FFTW_ESTIMATE, FFTW_UNALIGNED))
        !$omp end critical
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i = 1, size(rstack,3)
            if( live(i) ) call fftwf_execute_dft_c2r(plan, cstack(:,:,i), rstack(:,:,i))
        end do
        !$omp end parallel do
        !$omp critical
        call fftwf_destroy_plan(plan)
        !$omp end critical
    end subroutine ifft_noshift_stack

    ! The row that holds the components of frequency k along the second axis in a half spectrum of n rows: zero
    ! and the positive frequencies first, then the negative ones from minus the Nyquist frequency. A crop to m rows
    ! keeps the frequencies from -m/2 to m/2 - 1
    elemental integer function spectrum_row( k, n )
        integer, intent(in) :: k, n
        spectrum_row = k + 1 + merge(n, 0, k < 0)
    end function spectrum_row

    ! Half spectra held as fft leaves an image, the image index last, cropped to the size of cropped: the columns
    ! from zero to the cropped grid's Nyquist frequency and the rows from minus it to one short of it are copied,
    ! which are the components fft_crop_frames keeps, with their values: the origin is the centre pixel of either grid
    module subroutine crop_spectra( cstack, cropped )
        complex(kind=c_float_complex), contiguous, intent(in)  :: cstack(:,:,:)
        complex(kind=c_float_complex), contiguous, intent(out) :: cropped(:,:,:)
        integer :: i, k, nhc, ny, nyc
        nhc = size(cropped,1)
        ny  = size(cstack,2)
        nyc = size(cropped,2)
        if( size(cropped,3) /= size(cstack,3) ) THROW_HARD('one cropped half spectrum a half spectrum; crop_spectra')
        if( mod(ny,2) /= 0 .or. mod(nyc,2) /= 0 ) THROW_HARD('odd image dimensions; crop_spectra')
        if( nhc > size(cstack,1) .or. nyc > ny ) THROW_HARD('the cropped grid is larger than the spectra; crop_spectra')
        !$omp parallel do collapse(2) default(shared) private(i,k) schedule(static) proc_bind(close)
        do i = 1,size(cstack,3)
            do k = -nyc/2,nyc/2-1
                cropped(:,spectrum_row(k, nyc),i) = cstack(:nhc,spectrum_row(k, ny),i)
            end do
        end do
        !$omp end parallel do
    end subroutine crop_spectra

    ! The real images of a stack of half spectra held as fft leaves an image, each as ifft leaves an image: not
    ! scaled, the origin at the centre pixel. The spectra are kept: a thread transforms its copy of one, taken
    ! with the sign of h + k, which moves the origin without a pass over the pixels. One thread's plan runs every
    ! image, so the bits do not depend on the team. Even sizes; call it outside a parallel region
    module subroutine ifft_stack( cstack, rstack )
        complex(kind=c_float_complex), contiguous, intent(in)    :: cstack(:,:,:)
        real(kind=c_float),            contiguous, intent(inout) :: rstack(:,:,:)
        complex(kind=c_float_complex), pointer, contiguous :: cwork(:,:,:)
        type(c_ptr) :: buffer, plan
        integer     :: i, k, ithr, nthr, nx, ny, nxc
        nx  = size(rstack,1)
        ny  = size(rstack,2)
        nxc = nx/2 + 1
        if( size(cstack,1) /= nxc .or. size(cstack,2) /= ny .or. size(cstack,3) /= size(rstack,3) )then
            THROW_HARD('the half spectra do not match the stack; ifft_stack')
        endif
        if( mod(nx,2) /= 0 .or. mod(ny,2) /= 0 ) THROW_HARD('odd image dimensions; ifft_stack')
        if( size(rstack,3) == 0 ) return
        nthr = omp_get_max_threads()
        !$omp critical
        buffer = fftwf_alloc_complex(int(nxc,c_size_t)*int(ny,c_size_t)*int(nthr,c_size_t))
        call c_f_pointer(buffer, cwork, [nxc,ny,nthr])
        plan = fftwf_plan_dft_c2r_2d(ny, nx, cwork, rstack, FFTW_ESTIMATE)
        !$omp end critical
        !$omp parallel do default(shared) private(i,k,ithr) schedule(static) proc_bind(close)
        do i = 1, size(rstack,3)
            ithr = omp_get_thread_num() + 1
            ! the second index runs over k = 0, 1, ... and then the negative ones: of the parity of k for an even size
            do k = 1,ny
                cwork(:,k,ithr)              = cstack(:,k,i)
                cwork(1+mod(k,2)::2,k,ithr) = -cwork(1+mod(k,2)::2,k,ithr)
            end do
            call fftwf_execute_dft_c2r(plan, cwork(:,:,ithr), rstack(:,:,i))
        end do
        !$omp end parallel do
        !$omp critical
        call fftwf_destroy_plan(plan)
        call fftwf_free(buffer)
        !$omp end critical
    end subroutine ifft_stack

    !===========================
    ! FT / image conversion
    !===========================

    module subroutine ft2img( self, which, img )
        class(image),     intent(inout) :: self
        character(len=*), intent(in)    :: which
        class(image),     intent(inout) :: img
        integer :: h,mh,k,mk,l,ml,lims(3,2),phys(3),indh,indk,indl
        integer :: which_flag
        logical :: didft
        complex :: comp
        if( .not.(self.eqdims.img) )then
            write(logfhandle,*) 'self%ldim: ', self%ldim
            write(logfhandle,*) 'img%ldim:  ', img%ldim
            THROW_HARD('non-equal dims; ft2img')
        endif
        didft = .false.
        if( .not. self%ft )then
            call self%fft()
            didft = .true.
        endif
        select case(which)
            case ('real')
                which_flag = 0
            case('power')
                which_flag = 1
            case('sqrt')
                which_flag = 2
            case ('log')
                which_flag = 3
            case('phase')
                which_flag = 4
            case DEFAULT
                THROW_HARD('unsupported mode: '//trim(which)//'; ft2img')
        end select
        call img%zero_and_unflag_ft
        lims = self%loop_lims(3)
        mh   = abs(lims(1,1))
        mk   = abs(lims(2,1))
        ml   = abs(lims(3,1))
        if( .not.self%wthreads .and. self%is_2d() )then
            do k=lims(2,1),lims(2,2)
                indk = min(max(1,k+mk+1),self%ldim(2))
                do h=lims(1,1),lims(1,2)
                    indh = min(max(1,h+mh+1),self%ldim(1))
                    comp = self%get_fcomp2D(h,k)
                    select case(which_flag)
                        case(0)
                            img%rmat(indh,indk,1) = real(comp)
                        case(1)
                            img%rmat(indh,indk,1) = real(comp*conjg(comp))
                        case(2)
                            img%rmat(indh,indk,1) = sqrt(real(comp*conjg(comp)))
                        case(3)
                            img%rmat(indh,indk,1) = log(1.0+real(comp*conjg(comp)))
                        case(4)
                            img%rmat(indh,indk,1) = phase_angle(comp)
                    end select
                end do
            end do
        else
            !$omp parallel do collapse(3) default(shared) private(h,k,l,phys,comp,indh,indk,indl)&
            !$omp schedule(static) proc_bind(close)
            do h=lims(1,1),lims(1,2)
                do k=lims(2,1),lims(2,2)
                    do l=lims(3,1),lims(3,2)
                        phys = self%comp_addr_phys(h,k,l)
                        comp = self%get_fcomp([h,k,l],phys)
                        indh = min(max(1,h+mh+1),self%ldim(1))
                        indk = min(max(1,k+mk+1),self%ldim(2))
                        indl = min(max(1,l+ml+1),self%ldim(3))
                        select case(which_flag)
                            case (0)
                                img%rmat(indh,indk,indl) = real(comp)
                            case(1)
                                img%rmat(indh,indk,indl) = real(comp*conjg(comp))
                            case(2)
                                img%rmat(indh,indk,indl) = sqrt(real(comp*conjg(comp)))
                            case (3)
                                img%rmat(indh,indk,indl) = log(1.0+real(comp*conjg(comp)))
                            case(4)
                                img%rmat(indh,indk,indl) = phase_angle(comp)
                        end select
                    end do
                end do
            end do
            !$omp end parallel do
        endif
        if( didft ) call self%ifft()
    end subroutine ft2img

    !===========================
    ! Padding / normalization
    !===========================

    ! keep serial
    module subroutine pad_fft( self, self_out )
        class(image), intent(in)    :: self
        class(image), intent(inout) :: self_out
        integer       :: n1, n2, n3, n1o, n2o, n3o, h1o, h2o, h3o
        integer       :: i, j, k, starts(3), stops(3), x0, y0, z0, xo, yo, zo
        real(c_float) :: scale_cmat
        ! determine input dims
        n1 = self%ldim(1)
        n2 = self%ldim(2)
        n3 = self%ldim(3)
        ! determine output dims
        n1o = self_out%ldim(1)
        n2o = self_out%ldim(2)
        n3o = self_out%ldim(3)
        h1o = n1o / 2
        h2o = n2o / 2
        h3o = n3o / 2
        ! compute start/stop positions (centered)
        starts = (self_out%ldim - self%ldim) / 2 + 1
        stops  = self_out%ldim - starts + 1
        ! clear out destination real buffer (phase origin will be applied by writing to fftshifted indices)
        self_out%ft   = .false.
        self_out%rmat = 0.0_c_float
        ! ============================================================
        ! PAD + FFTSHIFT (fused): write each source voxel directly
        ! to its fftshifted output index.
        ! Works for 2D (n3 = 1) and 3D (n3 > 1).
        ! ============================================================
        do k = 1, n3
            z0 = starts(3) + k - 1
            zo = modulo((z0 - 1) + h3o, n3o) + 1
            do j = 1, n2
                y0 = starts(2) + j - 1
                yo = modulo((y0 - 1) + h2o, n2o) + 1
                do i = 1, n1
                    x0 = starts(1) + i - 1
                    xo = modulo((x0 - 1) + h1o, n1o) + 1
                    ! write source (i,j,k) into fftshifted destination (xo,yo,zo)
                    self_out%rmat(xo, yo, zo) = self%rmat(i, j, k)
                end do
            end do
        end do
        ! ============================================================
        ! FFT (FFTW r2c) + normalization
        ! For 2D images the plan should be an r2c 2D plan (n3o should be 1).
        ! For 3D images the plan should be an r2c 3D plan.
        ! ============================================================
        call execute_r2c(self_out)
        scale_cmat = 1.0_c_float / real(n1o * n2o * n3o, c_float)
        self_out%cmat = self_out%cmat * scale_cmat
        self_out%ft   = .true.
    end subroutine pad_fft

    module subroutine norm_noise_fft( self, lmsk )
        class(image), intent(inout) :: self
        logical,      intent(in)    :: lmsk(self%ldim(1),self%ldim(2),self%ldim(3))
        integer       :: n1, n2, h1, h2, i, j, ii, jj, npix
        real(dp)      :: sum_dp, sum_sq_dp, mean_dp, var_dp, rnpix, xdp
        real(c_float) :: mean_sp, invstd_sp, scale_cmat, rswap
        n1 = self%ldim(1)
        n2 = self%ldim(2)
        h1 = n1/2
        h2 = n2/2
        ! ---- two-pass background mean/variance on unmasked pixels ----
        sum_dp    = 0.0_dp
        sum_sq_dp = 0.0_dp
        npix      = 0
        do j = 1, n2
            do i = 1, n1
                if (.not. lmsk(i,j,1)) then
                    xdp = real(self%rmat(i,j,1), dp)
                    sum_dp    = sum_dp    + xdp
                    sum_sq_dp = sum_sq_dp + xdp*xdp
                    npix      = npix + 1
                end if
            end do
        end do
        mean_dp = 0.0_dp
        var_dp  = 0.0_dp
        if (npix > 1) then
            rnpix   = real(npix, dp)
            mean_dp = sum_dp / rnpix
            var_dp  = (sum_sq_dp - sum_dp*sum_dp/rnpix) / real(npix-1,dp)
        end if
        mean_sp   = real(mean_dp, c_float)
        invstd_sp = 1.0_c_float
        if (var_dp > 0.0_dp) then
            invstd_sp = real(1.0_dp/sqrt(var_dp), c_float)
        end if
        ! ---- fftshift + normalization fused ----
        if (abs(real(mean_dp, kind=kind(1.0))) > TINY .or. invstd_sp /= 1.0_c_float) then
            do j = 1, h2
                jj = h2 + j
                do i = 1, h1
                    ii = h1 + i
                    rswap = (self%rmat(i, j, 1) - mean_sp) * invstd_sp
                    self%rmat(i, j, 1) = (self%rmat(ii, jj, 1) - mean_sp) * invstd_sp
                    self%rmat(ii, jj, 1) = rswap

                    rswap = (self%rmat(i, jj, 1) - mean_sp) * invstd_sp
                    self%rmat(i, jj, 1) = (self%rmat(ii, j, 1) - mean_sp) * invstd_sp
                    self%rmat(ii, j, 1) = rswap
                end do
            end do
        else
            do j = 1, h2
                jj = h2 + j
                do i = 1, h1
                    ii = h1 + i
                    rswap = self%rmat(i, j, 1)
                    self%rmat(i, j, 1)   = self%rmat(ii, jj, 1)
                    self%rmat(ii, jj, 1) = rswap

                    rswap = self%rmat(i, jj, 1)
                    self%rmat(i, jj, 1)  = self%rmat(ii, j, 1)
                    self%rmat(ii, j, 1)  = rswap
                end do
            end do
        end if
        ! ---- FFT + scale ----
        call execute_r2c(self)
        scale_cmat = 1.0_c_float / real(n1*n2, c_float)
        self%cmat  = self%cmat * scale_cmat
        self%ft    = .true.
    end subroutine norm_noise_fft

    !  renorm=.false. skips the noise normalization, for input that already carries it.
    !  This matters for Fourier-cropped input: cropping removes most of the noise power,
    !  so re-normalizing against the cropped background would rescale the image by the
    !  crop factor while leaving the CTF and sigma2 weights untouched.
    module subroutine norm_noise_taper_edge_pad_fft(self, lmsk, self_out, renorm)
        class(image),      intent(inout) :: self
        logical,           intent(in)    :: lmsk(self%ldim(1), self%ldim(2), self%ldim(3))
        class(image),      intent(inout) :: self_out
        logical, optional, intent(in)    :: renorm
        logical :: l_renorm
        integer :: n1, n2, n1o, n2o, h1o, h2o
        integer :: i, j, npix, starts(3), x0, y0, xo, yo, winsz
        ! Normalization stats in DP (scalars only)
        real(dp)      :: mean_dp, var_dp, sum_dp, sum_sq_dp, rnpix, invstd_dp
        real(c_float) :: mean_sp, invstd_sp, scale_cmat, x_sp
        logical       :: do_norm
        ! --- taper vars (square, 2D, n3=1) ---
        integer       :: n, wtap, wavg, wbg, j1, j2, border_count
        real(dp)      :: bg_fill_dp, border_sum_dp, edge_mean_dp
        real(c_float) :: alpha_sp, inv_wtap_sp, inv_n_sp
        ! Edge profiles remain single precision (cheap+stable)
        real(c_float) :: x_start(self%ldim(2)), x_stop(self%ldim(2))
        real(c_float) :: x_smooth_start(self%ldim(2)), x_smooth_stop(self%ldim(2))
        real(c_float) :: y_start(self%ldim(1)), y_stop(self%ldim(1))
        real(c_float) :: y_smooth_start(self%ldim(1)), y_smooth_stop(self%ldim(1))
        real(c_float) :: edge_avg(self%ldim(1))
        l_renorm = .true.
        if( present(renorm) ) l_renorm = renorm
        winsz = nint(COSMSKHALFWIDTH)
        ! n3 is always 1 here
        n1  = self%ldim(1)
        n2  = self%ldim(2)
        n   = n1 ! assume square: n1==n2
        n1o = self_out%ldim(1)
        n2o = self_out%ldim(2)
        h1o = n1o/2
        h2o = n2o/2
        ! ============================================================
        ! 1) TAPER EDGES (in-place on self) + compute edge_mean
        !    Edge-profile arrays are SP; only scalar accumulations are DP.
        ! ============================================================
        wtap = min(max(winsz, 0), n/2)
        wbg  = max(1, winsz/2)
        wbg  = min(wbg, n/2)
        if (wtap > 0) then
            wavg = min(max(1, wtap/8), n)
            inv_n_sp = 1.0_c_float / real(wavg, c_float)
            ! ---- Pass 1: X edges ----
            do j = 1, n
                ! sum() is SP; stable enough for small wavg (~<=32); cheap
                x_start(j) = sum(self%rmat(1:wavg,     j, 1)) * inv_n_sp
                x_stop (j) = sum(self%rmat(n-wavg+1:n, j, 1)) * inv_n_sp
            end do
            edge_avg(:) = 0.5_c_float * (x_start(:) + x_stop(:))
            x_start(:)  = x_start(:) - edge_avg(:)
            x_stop(:)   = x_stop(:)  - edge_avg(:)
            ! Fixed 3-point smoothing along y
            do j = 1, n
                j1 = max(1, j-1)
                j2 = min(n, j+1)
                inv_n_sp = 1.0_c_float / real(j2 - j1 + 1, c_float)
                x_smooth_start(j) = sum(x_start(j1:j2)) * inv_n_sp
                x_smooth_stop (j) = sum(x_stop (j1:j2)) * inv_n_sp
            end do
            inv_wtap_sp = 1.0_c_float / real(wtap, c_float)
            do i = 1, wtap
                alpha_sp = real(wtap - i + 1, c_float) * inv_wtap_sp
                self%rmat(i, 1:n, 1) = self%rmat(i, 1:n, 1) - x_smooth_start(:) * alpha_sp
            end do
            do i = n - wtap + 1, n
                alpha_sp = real(wtap + i - n, c_float) * inv_wtap_sp
                self%rmat(i, 1:n, 1) = self%rmat(i, 1:n, 1) - x_smooth_stop(:) * alpha_sp
            end do
            ! ---- Pass 2: Y edges ----
            inv_n_sp = 1.0_c_float / real(wavg, c_float)
            do i = 1, n
                y_start(i) = sum(self%rmat(i, 1:wavg,     1)) * inv_n_sp
                y_stop (i) = sum(self%rmat(i, n-wavg+1:n, 1)) * inv_n_sp
            end do
            edge_avg(:) = 0.5_c_float * (y_start(:) + y_stop(:))
            y_start(:)  = y_start(:) - edge_avg(:)
            y_stop(:)   = y_stop(:)  - edge_avg(:)
            ! Fixed 3-point smoothing along x
            do i = 1, n
                j1 = max(1, i-1)
                j2 = min(n, i+1)
                inv_n_sp = 1.0_c_float / real(j2 - j1 + 1, c_float)
                y_smooth_start(i) = sum(y_start(j1:j2)) * inv_n_sp
                y_smooth_stop (i) = sum(y_stop (j1:j2)) * inv_n_sp
            end do
            do j = 1, wtap
                alpha_sp = real(wtap - j + 1, c_float) * inv_wtap_sp
                self%rmat(1:n, j, 1) = self%rmat(1:n, j, 1) - y_smooth_start(:) * alpha_sp
            end do
            do j = n - wtap + 1, n
                alpha_sp = real(wtap + j - n, c_float) * inv_wtap_sp
                self%rmat(1:n, j, 1) = self%rmat(1:n, j, 1) - y_smooth_stop(:) * alpha_sp
            end do
        end if
        ! Compute edge_mean using DP scalar accumulation (avoids SP overflow/rounding)
        border_sum_dp = 0.0_dp
        border_sum_dp = border_sum_dp + sum( real(self%rmat(1:wbg,       1:n,        1), dp) )
        border_sum_dp = border_sum_dp + sum( real(self%rmat(n-wbg+1:n,   1:n,        1), dp) )
        border_sum_dp = border_sum_dp + sum( real(self%rmat(wbg+1:n-wbg, 1:wbg,      1), dp) )
        border_sum_dp = border_sum_dp + sum( real(self%rmat(wbg+1:n-wbg, n-wbg+1:n,  1), dp) )
        border_count  = 4*wbg*n - 4*wbg*wbg
        edge_mean_dp  = border_sum_dp / real(border_count, dp)
        ! ============================================================
        ! 2) NOISE NORMALIZATION (mask-based) on tapered self (DP scalars)
        ! ============================================================
        sum_dp    = 0.0_dp
        sum_sq_dp = 0.0_dp
        npix      = 0
        do j = 1, n2
            do i = 1, n1
                if (.not. lmsk(i,j,1)) then
                    npix = npix + 1
                    x_sp = self%rmat(i,j,1)
                    sum_dp    = sum_dp    + real(x_sp, dp)
                    sum_sq_dp = sum_sq_dp + real(x_sp, dp) * real(x_sp, dp)
                end if
            end do
        end do
        mean_dp   = 0.0_dp
        var_dp    = 0.0_dp
        invstd_dp = 1.0_dp
        do_norm   = .false.
        if (npix > 1 .and. l_renorm) then
            rnpix   = real(npix, dp)
            mean_dp = sum_dp / rnpix
            var_dp  = (sum_sq_dp - sum_dp * sum_dp / rnpix) / real(npix - 1, dp)
            if (is_a_number(real(var_dp, kind=kind(1.0))) .and. var_dp > 0.0_dp) then
                invstd_dp = 1.0_dp / sqrt(var_dp)
                do_norm = (abs(real(mean_dp, kind=kind(1.0))) > TINY .or. invstd_dp /= 1.0_dp)
            end if
        end if
        ! Keep SP versions for the per-pixel fast path
        mean_sp   = real(mean_dp, c_float)
        invstd_sp = real(invstd_dp, c_float)
        ! ============================================================
        ! 3) PAD + FFTSHIFT (fused) + apply normalization while copying
        !    Pad background is edge_mean transformed when normalization is used
        ! ============================================================
        starts = (self_out%ldim - self%ldim) / 2 + 1
        if (do_norm) then
            bg_fill_dp = (edge_mean_dp - mean_dp) * invstd_dp
        else
            bg_fill_dp = edge_mean_dp
        end if
        self_out%ft   = .false.
        self_out%rmat = real(bg_fill_dp, c_float)
        if (do_norm) then
            do j = 1, n2
                y0 = starts(2) + j - 1
                yo = modulo((y0 - 1) + h2o, n2o) + 1
                do i = 1, n1
                    x0 = starts(1) + i - 1
                    xo = modulo((x0 - 1) + h1o, n1o) + 1
                    self_out%rmat(xo, yo, 1) = (self%rmat(i,j,1) - mean_sp) * invstd_sp
                end do
            end do
        else
            do j = 1, n2
                y0 = starts(2) + j - 1
                yo = modulo((y0 - 1) + h2o, n2o) + 1
                do i = 1, n1
                    x0 = starts(1) + i - 1
                    xo = modulo((x0 - 1) + h1o, n1o) + 1
                    self_out%rmat(xo, yo, 1) = self%rmat(i,j,1)
                end do
            end do
        end if
        ! ============================================================
        ! 4) FFT (FFTW r2c) + scale with reciprocal (OUTPUT size)
        ! ============================================================
        call execute_r2c(self_out)
        scale_cmat    = 1.0_c_float / real(n1o*n2o, c_float)
        self_out%cmat = self_out%cmat * scale_cmat
        self_out%ft   = .true.
    end subroutine norm_noise_taper_edge_pad_fft

    ! the phase origin's swap and the transform of an image already normalized
    module subroutine swap_fft( self )
        class(image), intent(inout) :: self
        integer       :: n1, n2, h1, h2, i, j, ii, jj
        real(c_float) :: scale_cmat, rswap
        n1 = self%ldim(1)
        n2 = self%ldim(2)
        h1 = n1/2
        h2 = n2/2
        ! SHIFT TO PHASE ORIGIN (fftshift)
        do j = 1, h2
            jj = h2 + j
            do i = 1, h1
                ii = h1 + i
                rswap = self%rmat(i, j, 1)
                self%rmat(i, j, 1)   = self%rmat(ii, jj, 1)
                self%rmat(ii, jj, 1) = rswap
                rswap = self%rmat(i, jj, 1)
                self%rmat(i, jj, 1)  = self%rmat(ii, j, 1)
                self%rmat(ii, j, 1)  = rswap
            end do
        end do
        ! FFT (FFTW r2c) + scale with reciprocal
        call execute_r2c(self)
        scale_cmat = 1.0_c_float / real(n1*n2, c_float)
        self%cmat  = self%cmat * scale_cmat
        self%ft    = .true.
    end subroutine swap_fft

    ! self_out receives the Fourier crop of self, a transform at its box or already cropped to self_out's, with
    ! the phase of shvec (pixels of self_out; not applied below SHTHRESH on both axes)
    module subroutine clip_shift( self, self_out, shvec )
        class(image), intent(in)    :: self
        class(image), intent(inout) :: self_out
        real,         intent(in)    :: shvec(2)
        real, parameter :: SHTHRESH = 0.001
        complex(c_float_complex) :: w1, w2, ph0, ph_h, ph_k, phase
        real(dp)                 :: sh(2)
        integer                  :: h, k, hp, lims(3,2), kpi, kpo
        real(c_float)            :: ratio
        logical                  :: k_neg
        lims  = self_out%fit%loop_lims(2)
        ratio = real(self%ldim(1), c_float) / real(self_out%ldim(1), c_float)
        if (abs(shvec(1)) > SHTHRESH .or. abs(shvec(2)) > SHTHRESH) then
            sh = real(shvec * self_out%shconst(1:2), dp)
            ! phase increments exp(i*sh1), exp(i*sh2)
            w1 = cmplx( real(cos(sh(1)), c_float), real(sin(sh(1)), c_float), kind=c_float_complex )
            w2 = cmplx( real(cos(sh(2)), c_float), real(sin(sh(2)), c_float), kind=c_float_complex )
            ! starting phase for h: exp(i*hmin*sh1)
            ph0 = cmplx( real(cos(real(lims(1,1),dp)*sh(1)), c_float), &
                        real(sin(real(lims(1,1),dp)*sh(1)), c_float), kind=c_float_complex )
            ! starting phase for k: exp(i*kmin*sh2)
            ph_k = cmplx( real(cos(real(lims(2,1),dp)*sh(2)), c_float), &
                        real(sin(real(lims(2,1),dp)*sh(2)), c_float), kind=c_float_complex )
            do k = lims(2,1), lims(2,2)
                k_neg =  k < 0
                kpi   = merge(k + 1 + self%ldim(2)    , k + 1, k_neg)
                kpo   = merge(k + 1 + self_out%ldim(2), k + 1, k_neg)
                ph_h  = ph0
                do h = lims(1,1), lims(1,2)
                    hp = h + 1
                    phase = ph_k * ph_h
                    self_out%cmat(hp, kpo, 1) = self%cmat(hp, kpi, 1) * phase
                    ph_h = ph_h * w1
                end do
                ph_k = ph_k * w2
            end do
        else
            ! CLIP only
            do k = lims(2,1), lims(2,2)
                k_neg =  k < 0
                kpi   = merge(k + 1 + self%ldim(2)    , k + 1, k_neg)
                kpo   = merge(k + 1 + self_out%ldim(2), k + 1, k_neg)
                do h = lims(1,1), lims(1,2)
                    hp = h + 1
                    self_out%cmat(hp, kpo, 1) = self%cmat(hp, kpi, 1)
                end do
            end do
        endif
        call self_out%set_smpd(self%smpd * ratio)
        self_out%ft = .true.
    end subroutine clip_shift

    ! as clip_shift, with the transfer function's sign taken out of every coefficient
    module subroutine clip_shift_ctf_flip( self, self_out, shvec, tfun, ctfparms )
        use simple_ctf,      only: ctf
        use simple_math_ctf, only: ft_map_ctf_kernel
        class(image),    intent(in)    :: self
        class(image),    intent(inout) :: self_out
        real,            intent(in)    :: shvec(2)
        class(ctf),      intent(inout) :: tfun     ! CTF object
        type(ctfparams), intent(in)    :: ctfparms ! CTF parameters
        real, parameter :: SHTHRESH = 0.001
        real, parameter :: ONE      = 1.0
        complex(c_float_complex) :: w1, w2, ph0, ph_h, ph_k, phase
        real(dp)                 :: sh(2)
        integer                  :: h, k, hp, lims(3,2), kpi, kpo
        real(c_float)            :: ratio
        logical                  :: k_neg
        type(ctfvars)            :: ctfvals
        real                     :: sum_df, diff_df, angast, amp_contr_const, wl, half_wl2_cs, tval
        !---initialize CTF
        call tfun%init(ctfparms%dfx, ctfparms%dfy, ctfparms%angast) ! conversions
        ctfvals         = tfun%get_ctfvars(ctfparms%phshift)
        wl              = ctfvals%wl
        half_wl2_cs     = 0.5 * wl * wl * ctfvals%cs
        sum_df          = ctfvals%dfx + ctfvals%dfy
        diff_df         = ctfvals%dfx - ctfvals%dfy
        angast          = ctfvals%angast
        amp_contr_const = ctfvals%amp_contr_const
        !---end initialize CTF
        lims  = self_out%fit%loop_lims(2)
        ratio = real(self%ldim(1), c_float) / real(self_out%ldim(1), c_float)
        if (abs(shvec(1)) > SHTHRESH .or. abs(shvec(2)) > SHTHRESH) then
            sh = real(shvec * self_out%shconst(1:2), dp)
            ! phase increments exp(i*sh1), exp(i*sh2)
            w1 = cmplx( real(cos(sh(1)), c_float), real(sin(sh(1)), c_float), kind=c_float_complex )
            w2 = cmplx( real(cos(sh(2)), c_float), real(sin(sh(2)), c_float), kind=c_float_complex )
            ! starting phase for h: exp(i*hmin*sh1)
            ph0 = cmplx( real(cos(real(lims(1,1),dp)*sh(1)), c_float), &
                        real(sin(real(lims(1,1),dp)*sh(1)), c_float), kind=c_float_complex )
            ! starting phase for k: exp(i*kmin*sh2)
            ph_k = cmplx( real(cos(real(lims(2,1),dp)*sh(2)), c_float), &
                        real(sin(real(lims(2,1),dp)*sh(2)), c_float), kind=c_float_complex )
            do k = lims(2,1), lims(2,2)
                k_neg =  k < 0
                kpi   = merge(k + 1 + self%ldim(2)    , k + 1, k_neg)
                kpo   = merge(k + 1 + self_out%ldim(2), k + 1, k_neg)
                ph_h  = ph0
                do h = lims(1,1), lims(1,2)
                    hp    = h + 1
                    phase = ph_k * ph_h
                    tval  = sign(ONE,ft_map_ctf_kernel(h, k, sum_df, diff_df, angast, ctfvals%phshift, &
                        &amp_contr_const, wl, half_wl2_cs))
                    self_out%cmat(hp, kpo, 1) = self%cmat(hp, kpi, 1) * phase * tval
                    ph_h = ph_h * w1
                end do
                ph_k = ph_k * w2
            end do
        else
            ! CLIP only
            do k = lims(2,1), lims(2,2)
                k_neg =  k < 0
                kpi   = merge(k + 1 + self%ldim(2)    , k + 1, k_neg)
                kpo   = merge(k + 1 + self_out%ldim(2), k + 1, k_neg)
                do h = lims(1,1), lims(1,2)
                    hp = h + 1
                    tval = sign(ONE,ft_map_ctf_kernel(h, k, sum_df, diff_df, angast, ctfvals%phshift, &
                        &amp_contr_const, wl, half_wl2_cs))
                    self_out%cmat(hp, kpo, 1) = self%cmat(hp, kpi, 1) * tval
                end do
            end do
        endif
        call self_out%set_smpd(self%smpd * ratio)
        self_out%ft = .true.
    end subroutine clip_shift_ctf_flip

    module subroutine norm_noise_fft_clip_shift( self, lmsk, self_out, shvec )
        class(image), intent(inout) :: self
        logical,      intent(in)    :: lmsk(self%ldim(1),self%ldim(2),self%ldim(3))
        class(image), intent(inout) :: self_out
        real,         intent(in)    :: shvec(2)
        call self%norm_noise_fft(lmsk)
        call self%clip_shift(self_out, shvec)
    end subroutine norm_noise_fft_clip_shift

    module subroutine norm_noise_fft_clip_shift_ctf_flip( self, lmsk, self_out, shvec, tfun, ctfparms )
        use simple_ctf, only: ctf
        class(image),    intent(inout) :: self
        logical,         intent(in)    :: lmsk(self%ldim(1),self%ldim(2),self%ldim(3))
        class(image),    intent(inout) :: self_out
        real,            intent(in)    :: shvec(2)
        class(ctf),      intent(inout) :: tfun     ! CTF object
        type(ctfparams), intent(in)    :: ctfparms ! CTF parameters
        call self%norm_noise_fft(lmsk)
        call self%clip_shift_ctf_flip(self_out, shvec, tfun, ctfparms)
    end subroutine norm_noise_fft_clip_shift_ctf_flip

    ! as norm_noise_fft_clip_shift, for an image already noise-normalized
    module subroutine fft_clip_shift( self, self_out, shvec )
        class(image), intent(inout) :: self
        class(image), intent(inout) :: self_out
        real,         intent(in)    :: shvec(2)
        call self%swap_fft
        call self%clip_shift(self_out, shvec)
    end subroutine fft_clip_shift

    ! as norm_noise_fft_clip_shift_ctf_flip, for an image already noise-normalized
    module subroutine fft_clip_shift_ctf_flip( self, self_out, shvec, tfun, ctfparms )
        use simple_ctf, only: ctf
        class(image),    intent(inout) :: self
        class(image),    intent(inout) :: self_out
        real,            intent(in)    :: shvec(2)
        class(ctf),      intent(inout) :: tfun     ! CTF object
        type(ctfparams), intent(in)    :: ctfparms ! CTF parameters
        call self%swap_fft
        call self%clip_shift_ctf_flip(self_out, shvec, tfun, ctfparms)
    end subroutine fft_clip_shift_ctf_flip

    ! Fused: noise-normalize (on unmasked bg) + fftshift + soft-avg mask + FFT + power spectrum
    !
    ! This is a *fuse-only* drop-in building block for later optimization:
    !    1) norm_noise (two-pass stats on .not. lmsk, then fftshift + normalize)
    !    2) mask2D_softavg (uses mem_msk_* tables + cosedge_r2_2d)
    !    3) FFT r2c + scale
    !    4) power_spectrum (2D path)
    !
    ! Assumptions:
    !    - 2D images: self%ldim(3)=1
    !    - self has plan_fwd, rmat/cmat allocated
    !    - mem_msk_cs2/mem_msk_cs2 are already memoized for this image size
    module subroutine norm_noise_mask_fft_powspec( self, lmsk, mskrad, spec )
        class(image), intent(inout) :: self
        logical,      intent(in)    :: lmsk(self%ldim(1), self%ldim(2), self%ldim(3))
        real,         intent(in)    :: mskrad
        real,         intent(inout) :: spec(fdim(self%ldim(1)) - 1)
        ! ---- locals: norm_noise_fft ----
        integer       :: n1, n2, h1, h2, i, j, ii, jj, npix
        real(dp)      :: sum_dp, sum_sq_dp, mean_dp, var_dp, rnpix, xdp
        real(c_float) :: mean_sp, invstd_sp, scale_cmat, rswap
        ! ---- locals: mask2D_softavg ----
        real     :: ave, e
        integer  :: np, n1l, n2l
        real(dp) :: sv
        ! ---- locals: power_spectrum (2D only) ----
        real(dp) :: dspec (fdim(self%ldim(1)) - 1)
        integer  :: filtsz, sh, hp, kpi
        ! ============================================================
        ! 1) NORM_NOISE (two-pass) + fftshift + normalize (fused)
        ! ============================================================
        n1 = self%ldim(1)
        n2 = self%ldim(2)
        h1 = n1/2
        h2 = n2/2
        if( mem_pspec_box /= n1 .or. abs(mem_pspec_mskrad - mskrad) >= 1.e-6 .or. &
            &.not.allocated(mem_pspec_mask) .or. .not.allocated(mem_pspec_bg) .or. &
            &.not.allocated(mem_pspec_shell) .or. .not.allocated(mem_pspec_counts) )then
            if( OMP_IN_PARALLEL() ) THROW_HARD('power spectrum geometry not memoized; norm_noise_mask_fft_powspec')
            call self%memoize_powspec_coords(mskrad)
        endif
        sum_dp    = 0.0_dp
        sum_sq_dp = 0.0_dp
        npix      = 0
        do j = 1, n2
            do i = 1, n1
                if (.not. lmsk(i,j,1)) then
                    xdp = real(self%rmat(i,j,1), dp)
                    sum_dp    = sum_dp    + xdp
                    sum_sq_dp = sum_sq_dp + xdp*xdp
                    npix      = npix + 1
                end if
            end do
        end do
        mean_dp = 0.0_dp
        var_dp  = 0.0_dp
        if (npix > 1) then
            rnpix   = real(npix, dp)
            mean_dp = sum_dp / rnpix
            var_dp  = (sum_sq_dp - sum_dp*sum_dp/rnpix) / real(npix-1, dp)
        end if
        mean_sp   = real(mean_dp, c_float)
        invstd_sp = 1.0_c_float
        if (var_dp > 0.0_dp) then
            invstd_sp = real(1.0_dp/sqrt(var_dp), c_float)
        end if
        ! ---- fftshift + apply normalization on the fly ----
        if (abs(real(mean_dp, kind=kind(1.0))) > TINY .or. invstd_sp /= 1.0_c_float) then
            do j = 1, h2
                jj = h2 + j
                do i = 1, h1
                    ii = h1 + i
                    rswap = (self%rmat(i,  j,  1) - mean_sp) * invstd_sp
                    self%rmat(i,  j,  1) = (self%rmat(ii, jj, 1) - mean_sp) * invstd_sp
                    self%rmat(ii, jj, 1) = rswap
                    rswap = (self%rmat(i,  jj, 1) - mean_sp) * invstd_sp
                    self%rmat(i,  jj, 1) = (self%rmat(ii, j,  1) - mean_sp) * invstd_sp
                    self%rmat(ii, j,  1) = rswap
                end do
            end do
        else
            do j = 1, h2
                jj = h2 + j
                do i = 1, h1
                    ii = h1 + i
                    rswap = self%rmat(i,  j,  1)
                    self%rmat(i,  j,  1)   = self%rmat(ii, jj, 1)
                    self%rmat(ii, jj, 1)   = rswap
                    rswap = self%rmat(i,  jj, 1)
                    self%rmat(i,  jj, 1)  = self%rmat(ii, j,  1)
                    self%rmat(ii, j,  1)  = rswap
                end do
            end do
        end if
        ! ============================================================
        ! 2) MASK (softavg) in real-space (same math as mask2D_softavg)
        ! ============================================================
        n1l = n1
        n2l = n2
        sv = 0.0_dp
        np = 0
        do j = 1, n2l
            do i = 1, n1l
                if (mem_pspec_bg(i,j)) then
                    np = np + 1
                    sv = sv + real(self%rmat(i,j,1), dp)
                endif
            end do
        end do
        if (np <= 0) return
        ave = real(sv / real(np, dp))
        do j = 1, n2l
            do i = 1, n1l
                e  = mem_pspec_mask(i,j)
                if (e < 0.0001) then
                    self%rmat(i,j,1) = ave
                else if (e < 0.9999) then
                    self%rmat(i,j,1) = e*self%rmat(i,j,1) + (1.0-e)*ave
                endif
            end do
        end do
        ! ============================================================
        ! 3) FFT (r2c) + scale (same as norm_noise_fft)
        ! ============================================================
        call execute_r2c(self)
        scale_cmat = 1.0_c_float / real(n1*n2, c_float)
        self%cmat  = self%cmat * scale_cmat
        self%ft    = .true.
        ! ============================================================
        ! 4) POWER SPECTRUM (2D path from power_spectrum)
        ! ============================================================
        filtsz = fdim(self%ldim(1)) - 1
        dspec  = 0.0_dp
        do kpi = 1, n2
            do hp = 1, fdim(n1)
                sh = mem_pspec_shell(hp,kpi)
                if (sh == 0) cycle
                dspec(sh)  = dspec(sh)  + real(csq_fast(self%cmat(hp, kpi, 1)), dp)
            end do
        end do
        where(mem_pspec_counts > 0)
            dspec = dspec / real(mem_pspec_counts, dp)
        end where
        spec = real(dspec, kind=sp)
    end subroutine norm_noise_mask_fft_powspec

    module subroutine mask_pad_fft( self, mskrad, self_out )
        class(image), intent(inout) :: self
        real,         intent(in)    :: mskrad
        class(image), intent(inout) :: self_out
        integer :: n1, n2, h1, h2, n1o, n2o, h1o, h2o, i, j, x0, y0, minlen, np, starts(3)
        ! Edge-mean (border-band) vars
        integer  :: wbg, wbg1, wbg2, i1, i2, j1, j2, border_count
        real(dp) :: sv, border_sum_dp, edge_mean_dp
        ! Masking vars
        real(c_float) :: rad_sq, ave, r2, e, scale_cmat, cis2, cjs2, v_val, edge_mean_sp
        real(c_float), parameter :: EPS_E = 1.e-4_c_float
        real(c_float), parameter :: ONE   = 1.0_c_float
        ! Precomputed output index maps (avoid modulo in inner loop)
        integer :: xo_map(self%ldim(1)), yo_map(self%ldim(2)), yo
        ! --------------------------
        ! dims
        ! --------------------------
        n1  = self%ldim(1)
        n2  = self%ldim(2)
        h1  = n1/2
        h2  = n2/2
        n1o = self_out%ldim(1)
        n2o = self_out%ldim(2)
        h1o = n1o/2
        h2o = n2o/2
        ! Center placement
        starts = (self_out%ldim - self%ldim) / 2 + 1
        ! Precompute mapping from input indices -> padded+fftswapped output indices
        do i = 1, n1
            x0        = starts(1) + i - 1
            xo_map(i) = modulo((x0 - 1) + h1o, n1o) + 1
        end do
        do j = 1, n2
            y0        = starts(2) + j - 1
            yo_map(j) = modulo((y0 - 1) + h2o, n2o) + 1
        end do
        ! ============================================================
        ! 1) Compute average outside radius (ave)
        ! ============================================================
        minlen = minval(self%ldim(1:2))
        minlen = min(nint(2.0*(mskrad + COSMSKHALFWIDTH)), minlen)
        rad_sq = real(mskrad*mskrad, c_float)
        sv = 0.0_dp
        np = 0
        do i = 1, n1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                r2 = cis2 + mem_msk_cs2(j)
                if (r2 > rad_sq) then
                    np = np + 1
                    sv = sv + real(self%rmat(i,j,1), dp)
                end if
            end do
        end do
        if (np > 0) then
            ave = real(sv / real(np, dp), c_float)
        else
            ave = 0.0_c_float
        end if
        ! ============================================================
        ! 2) Compute post-mask edge_mean from a border band (like taper routine)
        !    BUT: do it without storing the full masked image.
        ! ============================================================
        wbg  = max(1, nint(COSMSKHALFWIDTH) / 2)
        wbg1 = min(wbg, n1/2)
        wbg2 = min(wbg, n2/2)
        border_sum_dp = 0.0_dp
        ! Define interior bounds (exclude top/bottom bands for left/right bands)
        i1 = wbg1 + 1
        i2 = n1 - wbg1
        j1 = wbg2 + 1
        j2 = n2 - wbg2
        ! Helper: accumulate masked value at (i,j)
        ! (Inline repeated for performance in this serial routine)
        ! -- Top band: i = 1:wbg1, all j
        do i = 1, wbg1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                cjs2 = mem_msk_cs2(j)
                v_val = self%rmat(i,j,1)
                r2 = cis2 + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)
                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if
                border_sum_dp = border_sum_dp + real(v_val, dp)
            end do
        end do
        ! -- Bottom band: i = n1-wbg1+1:n1, all j
        do i = n1 - wbg1 + 1, n1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                cjs2 = mem_msk_cs2(j)
                v_val = self%rmat(i,j,1)
                r2 = cis2 + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)
                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if
                border_sum_dp = border_sum_dp + real(v_val, dp)
            end do
        end do
        ! -- Left band: j = 1:wbg2, rows excluding top/bottom bands
        if (i1 <= i2) then
            do i = i1, i2
                cis2 = mem_msk_cs2(i)
                do j = 1, wbg2
                    cjs2 = mem_msk_cs2(j)
                    v_val = self%rmat(i,j,1)
                    r2 = cis2 + cjs2
                    e  = cosedge_r2_2d(r2, minlen, mskrad)
                    if (e < EPS_E) then
                        v_val = ave
                    else if (e < (ONE - EPS_E)) then
                        v_val = e*v_val + (ONE - e)*ave
                    end if
                    border_sum_dp = border_sum_dp + real(v_val, dp)
                end do
            end do
            ! -- Right band: j = n2-wbg2+1:n2, rows excluding top/bottom bands
            do i = i1, i2
                cis2 = mem_msk_cs2(i)
                do j = n2 - wbg2 + 1, n2
                    cjs2 = mem_msk_cs2(j)
                    v_val = self%rmat(i,j,1)
                    r2 = cis2 + cjs2
                    e  = cosedge_r2_2d(r2, minlen, mskrad)
                    if (e < EPS_E) then
                        v_val = ave
                    else if (e < (ONE - EPS_E)) then
                        v_val = e*v_val + (ONE - e)*ave
                    end if
                    border_sum_dp = border_sum_dp + real(v_val, dp)
                end do
            end do
        end if
        ! Count border pixels (avoid double-counting corners by excluding top/bottom in left/right bands)
        border_count = 2*wbg1*n2 + 2*wbg2*max(0, (n1 - 2*wbg1))
        if (border_count > 0) then
            edge_mean_dp = border_sum_dp / real(border_count, dp)
        else
            edge_mean_dp = real(ave, dp)
        end if
        edge_mean_sp = real(edge_mean_dp, c_float)
        ! ============================================================
        ! 3) Pad background with edge_mean (post-mask) then write masked pixels
        !    directly into padded+fftswapped output
        ! ============================================================
        self_out%ft   = .false.
        self_out%rmat = edge_mean_sp
        do j = 1, n2
            cjs2 = mem_msk_cs2(j)
            yo   = yo_map(j)
            do i = 1, n1
                cis2 = mem_msk_cs2(i)
                v_val = self%rmat(i,j,1)

                r2 = cis2 + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)

                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if

                self_out%rmat(xo_map(i), yo, 1) = v_val
            end do
        end do
        ! ============================================================
        ! 4) FFT (FFTW r2c) + scale with reciprocal (OUTPUT size)
        ! ============================================================
        call execute_r2c(self_out)
        scale_cmat     = 1.0_c_float / real(n1o*n2o, c_float)
        self_out%cmat  = self_out%cmat * scale_cmat
        self_out%ft    = .true.
    end subroutine mask_pad_fft

    ! keep serial
    module subroutine ifft_mask_fft( self, mskrad )
        class(image), intent(inout) :: self
        real,         intent(in)    :: mskrad
        integer       :: n1, n2, h1, h2, i, j, ii, jj, minlen, np
        real(dp)      :: sv
        real(c_float) :: temp(self%ldim(1),self%ldim(2)), rad_sq, ave, r2, e, scale_cmat, cis2, cjs2
        real(c_float) :: v_val
        real(c_float), parameter :: EPS_E = 1.e-4_c_float
        real(c_float), parameter :: ONE   = 1.0_c_float
        n1 = self%ldim(1)
        n2 = self%ldim(2)
        h1 = n1/2
        h2 = n2/2
        ! ============================================================
        ! IFFT
        ! ============================================================
        call execute_c2r(self)
        self%ft = .false.
        ! ============================================================
        ! SHIFT TO PHASE ORIGIN (fftshift)
        ! ============================================================
        do j = 1, h2
            jj = h2 + j
            do i = 1, h1
                ii = h1 + i
                v_val = self%rmat(i ,j ,1);  self%rmat(i ,j ,1)  = self%rmat(ii,jj,1); self%rmat(ii,jj,1) = v_val
                v_val = self%rmat(i ,jj,1);  self%rmat(i ,jj,1)  = self%rmat(ii,j ,1); self%rmat(ii,j ,1) = v_val
            end do
        end do
        ! ============================================================
        ! MASK (softavg): compute average outside radius
        ! ============================================================
        minlen = minval(self%ldim(1:2))
        minlen = min(nint(2.0*(mskrad + COSMSKHALFWIDTH)), minlen)
        rad_sq = real(mskrad*mskrad, c_float)
        sv = 0.0_dp
        np = 0
        do i = 1, n1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                r2 = cis2 + mem_msk_cs2(j)
                if (r2 > rad_sq) then
                    np = np + 1
                    sv = sv + real(self%rmat(i,j,1), dp)
                end if
            end do
        end do
        if (np > 0) then
            ave = real(sv / real(np, dp), c_float)
        else
            ave = 0.0_c_float
        end if
        ! ============================================================
        ! FUSED PASS:
        !   - apply softavg mask
        !   - do second fftshift using temp buffer
        ! ============================================================
        do j = 1, n2
            cjs2 = mem_msk_cs2(j)
            do i = 1, n1
                v_val = self%rmat(i, j, 1)
                ! Apply softavg mask
                r2 = mem_msk_cs2(i) + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)
                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if

                temp(i, j) = v_val
            end do
        end do
        ! Now apply second fftshift from temp back to self%rmat
        do j = 1, n2
            jj = mod(j + h2 - 1, n2) + 1
            do i = 1, n1
                ii = mod(i + h1 - 1, n1) + 1
                self%rmat(ii, jj, 1) = temp(i, j)
            end do
        end do
        ! ============================================================
        ! FFT (FFTW r2c) + scale with reciprocal
        ! ============================================================
        call execute_r2c(self)
        scale_cmat = 1.0_c_float / real(n1*n2, c_float)
        self%cmat  = self%cmat * scale_cmat
        self%ft    = .true.
    end subroutine ifft_mask_fft

    ! keep serial
    module subroutine ifft_mask_pad_fft( self, mskrad, self_out )
        class(image), intent(inout) :: self
        real,         intent(in)    :: mskrad
        class(image), intent(inout) :: self_out
        integer :: n1, n2, h1, h2, n1o, n2o, h1o, h2o, i, j, ii, jj, x0, y0, minlen, np, starts(3)
        ! Edge-mean (border-band) vars
        integer  :: wbg, wbg1, wbg2, i1, i2, j1, j2, border_count
        real(dp) :: sv, border_sum_dp, edge_mean_dp
        ! Masking vars
        real(c_float) :: rad_sq, ave, r2, e, scale_cmat, cis2, cjs2, v_val, edge_mean_sp
        real(c_float), parameter :: EPS_E = 1.e-4_c_float
        real(c_float), parameter :: ONE   = 1.0_c_float
        ! Precomputed output index maps (avoid modulo in inner loop)
        integer :: xo_map(self%ldim(1)), yo_map(self%ldim(2)), yo
        ! --------------------------
        ! dims
        ! --------------------------
        n1  = self%ldim(1)
        n2  = self%ldim(2)
        h1  = n1/2
        h2  = n2/2
        n1o = self_out%ldim(1)
        n2o = self_out%ldim(2)
        h1o = n1o/2
        h2o = n2o/2
        ! Center placement
        starts = (self_out%ldim - self%ldim) / 2 + 1
        ! Precompute mapping from input indices -> padded+fftswapped output indices
        do i = 1, n1
            x0        = starts(1) + i - 1
            xo_map(i) = modulo((x0 - 1) + h1o, n1o) + 1
        end do
        do j = 1, n2
            y0        = starts(2) + j - 1
            yo_map(j) = modulo((y0 - 1) + h2o, n2o) + 1
        end do
        ! ============================================================
        ! 1) IFFT
        ! ============================================================
        call execute_c2r(self)
        self%ft = .false.
        call self%zero_padding ! self stays in real space
        ! ============================================================
        ! 2) SHIFT TO PHASE ORIGIN (fftshift)
        ! ============================================================
        do j = 1, h2
            jj = h2 + j
            do i = 1, h1
                ii = h1 + i
                v_val = self%rmat(i ,j ,1);  self%rmat(i ,j ,1)  = self%rmat(ii,jj,1); self%rmat(ii,jj,1) = v_val
                v_val = self%rmat(i ,jj,1);  self%rmat(i ,jj,1)  = self%rmat(ii,j ,1); self%rmat(ii,j ,1) = v_val
            end do
        end do
        ! ============================================================
        ! 3) Compute average outside radius (ave)
        ! ============================================================
        minlen = minval(self%ldim(1:2))
        minlen = min(nint(2.0*(mskrad + COSMSKHALFWIDTH)), minlen)
        rad_sq = real(mskrad*mskrad, c_float)
        sv = 0.0_dp
        np = 0
        do i = 1, n1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                r2 = cis2 + mem_msk_cs2(j)
                if (r2 > rad_sq) then
                    np = np + 1
                    sv = sv + real(self%rmat(i,j,1), dp)
                end if
            end do
        end do
        if (np > 0) then
            ave = real(sv / real(np, dp), c_float)
        else
            ave = 0.0_c_float
        end if
        ! ============================================================
        ! 4) Compute post-mask edge_mean from a border band (like taper routine)
        !    BUT: do it without storing the full masked image.
        ! ============================================================
        wbg  = max(1, nint(COSMSKHALFWIDTH) / 2)
        wbg1 = min(wbg, n1/2)
        wbg2 = min(wbg, n2/2)
        border_sum_dp = 0.0_dp
        ! Define interior bounds (exclude top/bottom bands for left/right bands)
        i1 = wbg1 + 1
        i2 = n1 - wbg1
        j1 = wbg2 + 1
        j2 = n2 - wbg2
        ! Helper: accumulate masked value at (i,j)
        ! (Inline repeated for performance in this serial routine)
        ! -- Top band: i = 1:wbg1, all j
        do i = 1, wbg1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                cjs2 = mem_msk_cs2(j)
                v_val = self%rmat(i,j,1)
                r2 = cis2 + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)
                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if
                border_sum_dp = border_sum_dp + real(v_val, dp)
            end do
        end do
        ! -- Bottom band: i = n1-wbg1+1:n1, all j
        do i = n1 - wbg1 + 1, n1
            cis2 = mem_msk_cs2(i)
            do j = 1, n2
                cjs2 = mem_msk_cs2(j)
                v_val = self%rmat(i,j,1)
                r2 = cis2 + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)
                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if
                border_sum_dp = border_sum_dp + real(v_val, dp)
            end do
        end do
        ! -- Left band: j = 1:wbg2, rows excluding top/bottom bands
        if (i1 <= i2) then
            do i = i1, i2
                cis2 = mem_msk_cs2(i)
                do j = 1, wbg2
                    cjs2 = mem_msk_cs2(j)
                    v_val = self%rmat(i,j,1)
                    r2 = cis2 + cjs2
                    e  = cosedge_r2_2d(r2, minlen, mskrad)
                    if (e < EPS_E) then
                        v_val = ave
                    else if (e < (ONE - EPS_E)) then
                        v_val = e*v_val + (ONE - e)*ave
                    end if
                    border_sum_dp = border_sum_dp + real(v_val, dp)
                end do
            end do
            ! -- Right band: j = n2-wbg2+1:n2, rows excluding top/bottom bands
            do i = i1, i2
                cis2 = mem_msk_cs2(i)
                do j = n2 - wbg2 + 1, n2
                    cjs2 = mem_msk_cs2(j)
                    v_val = self%rmat(i,j,1)
                    r2 = cis2 + cjs2
                    e  = cosedge_r2_2d(r2, minlen, mskrad)
                    if (e < EPS_E) then
                        v_val = ave
                    else if (e < (ONE - EPS_E)) then
                        v_val = e*v_val + (ONE - e)*ave
                    end if
                    border_sum_dp = border_sum_dp + real(v_val, dp)
                end do
            end do
        end if
        ! Count border pixels (avoid double-counting corners by excluding top/bottom in left/right bands)
        border_count = 2*wbg1*n2 + 2*wbg2*max(0, (n1 - 2*wbg1))
        if (border_count > 0) then
            edge_mean_dp = border_sum_dp / real(border_count, dp)
        else
            edge_mean_dp = real(ave, dp)
        end if
        edge_mean_sp = real(edge_mean_dp, c_float)
        ! ============================================================
        ! 5) Pad background with edge_mean (post-mask) then write masked pixels
        !    directly into padded+fftswapped output
        ! ============================================================
        self_out%ft   = .false.
        self_out%rmat = edge_mean_sp
        do j = 1, n2
            cjs2 = mem_msk_cs2(j)
            yo   = yo_map(j)
            do i = 1, n1
                cis2 = mem_msk_cs2(i)
                v_val = self%rmat(i,j,1)

                r2 = cis2 + cjs2
                e  = cosedge_r2_2d(r2, minlen, mskrad)

                if (e < EPS_E) then
                    v_val = ave
                else if (e < (ONE - EPS_E)) then
                    v_val = e*v_val + (ONE - e)*ave
                end if

                self_out%rmat(xo_map(i), yo, 1) = v_val
            end do
        end do
        ! ============================================================
        ! 6) FFT (FFTW r2c) + scale with reciprocal (OUTPUT size)
        ! ============================================================
        call execute_r2c(self_out)
        scale_cmat     = 1.0_c_float / real(n1o*n2o, c_float)
        self_out%cmat  = self_out%cmat * scale_cmat
        self_out%ft    = .true.
    end subroutine ifft_mask_pad_fft

    ! expand_ft is for getting a Fourier plane using the old SIMPLE logics
    module function expand_ft( self ) result( fplane )
        class(image), intent(in) :: self
        complex, allocatable :: fplane(:,:)
        integer :: xdim, ydim, h, k, phys(3)
        xdim = self%ldim(1)/2
        ydim = self%ldim(2)/2
        allocate(fplane(-xdim:xdim,-ydim:ydim))
        fplane = cmplx(0.,0.)
        do h=-xdim,xdim
            do k=-ydim,ydim
                phys        = self%comp_addr_phys(h,k,0)
                fplane(h,k) = self%get_fcomp([h,k,0],phys)
            end do
        end do
    end function expand_ft

    ! The forward transform. A volume's: every plane's 2D transform, then every row's z-lines, each plan run by the
    ! image's team on disjoint planes and rows of flat views of the buffer; inside a parallel region the team is the
    ! calling thread
    subroutine execute_r2c( img )
        class(image), intent(inout) :: img
        real(kind=c_float),            pointer, contiguous :: rflat(:)
        complex(kind=c_float_complex), pointer, contiguous :: cflat(:), cview(:)
        integer :: k, j, lo, nplane, nline
        if( img%ldim(3) == 1 )then
            call fftwf_execute_dft_r2c(img%plan_fwd, img%rmat, img%cmat)
            return
        endif
        call c_f_pointer(img%p, rflat, [2 * img%nc])
        call c_f_pointer(img%p, cflat, [img%nc])
        call c_f_pointer(img%p, cview, [img%nc])
        nplane = img%array_shape(1) * img%array_shape(2)
        nline  = (img%ldim(3) - 1) * nplane + img%array_shape(1)
        !$omp parallel do default(shared) private(k) schedule(static) proc_bind(close)&
        !$omp num_threads(img%fft_nthr) if(img%fft_nthr > 1)
        do k = 1, img%ldim(3)
            call fftwf_execute_dft_r2c(img%plan_fwd, rflat(2*(k-1)*nplane+1:2*k*nplane), cflat((k-1)*nplane+1:k*nplane))
        end do
        !$omp end parallel do
        !$omp parallel do default(shared) private(j,lo) schedule(static) proc_bind(close)&
        !$omp num_threads(img%fft_nthr) if(img%fft_nthr > 1)
        do j = 1, img%ldim(2)
            lo = (j - 1) * img%array_shape(1) + 1
            call fftwf_execute_dft(img%plan_fwd_line, cflat(lo:lo+nline-1), cview(lo:lo+nline-1))
        end do
        !$omp end parallel do
    end subroutine execute_r2c

    ! the backward transform, a volume's in the reverse order of execute_r2c
    subroutine execute_c2r( img )
        class(image), intent(inout) :: img
        real(kind=c_float),            pointer, contiguous :: rflat(:)
        complex(kind=c_float_complex), pointer, contiguous :: cflat(:), cview(:)
        integer :: k, j, lo, nplane, nline
        if( img%ldim(3) == 1 )then
            call fftwf_execute_dft_c2r(img%plan_bwd, img%cmat, img%rmat)
            return
        endif
        call c_f_pointer(img%p, rflat, [2 * img%nc])
        call c_f_pointer(img%p, cflat, [img%nc])
        call c_f_pointer(img%p, cview, [img%nc])
        nplane = img%array_shape(1) * img%array_shape(2)
        nline  = (img%ldim(3) - 1) * nplane + img%array_shape(1)
        !$omp parallel do default(shared) private(j,lo) schedule(static) proc_bind(close)&
        !$omp num_threads(img%fft_nthr) if(img%fft_nthr > 1)
        do j = 1, img%ldim(2)
            lo = (j - 1) * img%array_shape(1) + 1
            call fftwf_execute_dft(img%plan_bwd_line, cflat(lo:lo+nline-1), cview(lo:lo+nline-1))
        end do
        !$omp end parallel do
        !$omp parallel do default(shared) private(k) schedule(static) proc_bind(close)&
        !$omp num_threads(img%fft_nthr) if(img%fft_nthr > 1)
        do k = 1, img%ldim(3)
            call fftwf_execute_dft_c2r(img%plan_bwd, cflat((k-1)*nplane+1:k*nplane), rflat(2*(k-1)*nplane+1:2*k*nplane))
        end do
        !$omp end parallel do
    end subroutine execute_c2r

end submodule simple_image_fft
