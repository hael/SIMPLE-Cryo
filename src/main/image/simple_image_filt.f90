!@descr: image filtering and denoising
submodule (simple_image) simple_image_filt
implicit none
#include "simple_local_flags.inc"

contains

    module subroutine bp( self, hplim, lplim, width )
        class(image), intent(inout)        :: self
        real,         intent(in)           :: hplim, lplim
        real,         intent(in), optional :: width
        integer :: h, k, l, lims(3,2), phys(3)
        logical :: didft, dohp, dolp
        real    :: freq, hplim_freq, lplim_freq, wwidth, w
        wwidth =10.
        if( present(width) ) wwidth = width
        didft = .false.
        if( .not. self%ft )then
            call self%fft()
            didft = .true.
        endif
        dohp = abs(hplim) > TINY
        dolp = abs(lplim) > TINY
        ! a limit of 0 switches its filter off; converting it would divide by zero (get_find)
        hplim_freq = 0.
        lplim_freq = 0.
        if( dohp ) hplim_freq = self%fit%get_find(1,hplim)
        if( dolp ) lplim_freq = self%fit%get_find(1,lplim)
        lims = self%fit%loop_lims(2)
        if( self%wthreads )then
            !$omp parallel do private(h,k,l,freq,phys,w) default(shared)&
            !$omp collapse(3) proc_bind(close)
            do h=lims(1,1),lims(1,2)
                do k=lims(2,1),lims(2,2)
                    do l=lims(3,1),lims(3,2)
                        freq = hyp(h,k,l)
                        phys = self%comp_addr_phys(h,k,l)
                        if( dohp )then
                            if(freq .lt. hplim_freq) then
                                self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                            else if(freq .le. hplim_freq + wwidth) then
                                w = (1.-cos(((freq-hplim_freq)/wwidth)*pi))/2.
                                self%cmat(phys(1),phys(2),phys(3)) = &
                                    &self%cmat(phys(1),phys(2),phys(3)) * w
                            endif
                        endif
                        if( dolp )then
                            if(freq .gt. lplim_freq)then
                                self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                            else if(freq .ge. lplim_freq - wwidth)then
                                w = (cos(((freq-(lplim_freq-wwidth))/wwidth)*pi)+1.)/2.
                                self%cmat(phys(1),phys(2),phys(3)) = &
                                    &self%cmat(phys(1),phys(2),phys(3)) * w
                            endif
                        endif
                    end do
                end do
            end do
            !$omp end parallel do
        else
            do h=lims(1,1),lims(1,2)
                do k=lims(2,1),lims(2,2)
                    do l=lims(3,1),lims(3,2)
                        freq = hyp(h,k,l)
                        phys = self%comp_addr_phys(h,k,l)
                        if( dohp )then
                            if(freq .lt. hplim_freq) then
                                self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                            else if(freq .le. hplim_freq + wwidth) then
                                w = (1.-cos(((freq-hplim_freq)/wwidth)*pi))/2.
                                self%cmat(phys(1),phys(2),phys(3)) = &
                                    &self%cmat(phys(1),phys(2),phys(3)) * w
                            endif
                        endif
                        if( dolp )then
                            if(freq .gt. lplim_freq)then
                                self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                            else if(freq .ge. lplim_freq - wwidth)then
                                w = (cos(((freq-(lplim_freq-wwidth))/wwidth)*pi)+1.)/2.
                                self%cmat(phys(1),phys(2),phys(3)) = &
                                    &self%cmat(phys(1),phys(2),phys(3)) * w
                            endif
                        endif
                    end do
                end do
            end do
        endif
        if( didft ) call self%ifft()
    end subroutine bp

    module subroutine lp_background( self, mskvol, lp )
        class(image), intent(inout) :: self
        class(image), intent(in)    :: mskvol
        real,         intent(in)    :: lp
        type(image) :: weights, self_filt
        if( self%is_ft() ) THROW_HARD('only 4 real images; lp_background')
        if( self%ldim(3) == 1 ) THROW_HARD('only 4 volumes; lp_background')
        if( any((self%ldim-mskvol%ldim)/=0) ) THROW_HARD('inconsistent image/msk dimensions; lp_background')
        call self%zero_background
        call self_filt%new(self%ldim,self%smpd)
        call self_filt%copy(self)
        call weights%new(self%ldim,1.)
        call weights%copy(mskvol)
        ! self
        call self%mul(weights)
        ! self low-pass
        call self_filt%bp(0., lp)
        weights%rmat(1:self%ldim(1),1:self%ldim(2),1:self%ldim(3)) =&
            &1. - weights%rmat(1:self%ldim(1),1:self%ldim(2),1:self%ldim(3))
        call self_filt%mul(weights)
        ! addition
        call self%add(self_filt)
        ! clean
        call weights%kill
        call self_filt%kill
    end subroutine lp_background

    module subroutine bpgau2D( self, hp, lp )
        class(image), intent(inout) :: self
        real,         intent(in)    :: hp, lp
        real    :: hp_fwhm(2), hp_halfinvsigsq(2), hpa
        real    :: lp_fwhm(2), lp_halfinvsigsq(2), lpa
        integer :: phys(2), lims(3,2), h,k
        logical :: l_hp, l_lp
        if(.not.self%ft) THROW_HARD('Input image must be in the reciprocal domain')
        if(.not.self%is_2d()) THROW_HARD('Input image must be two-dimensional')
        lims = self%fit%loop_lims(2)
        l_hp = .false.
        if( hp > TINY )then
            l_hp = .true.
            hp_fwhm         = hp / self%smpd / real(self%ldim(1:2))
            hp_halfinvsigsq = 0.5 * (PI * 2.0 * hp_fwhm / 2.35482)**2
        endif
        l_lp = .false.
        if( lp > TINY )then
            l_lp = .true.
            lp_fwhm         = lp / self%smpd / real(self%ldim(1:2))
            lp_halfinvsigsq = 0.5 * (PI * 2.0 * lp_fwhm / 2.35482)**2
        endif
        !$omp parallel do collapse(2) schedule(static) default(shared) proc_bind(close)&
        !$omp private(h,k,hpa,lpa,phys)
        do h = lims(1,1),lims(1,2)
            do k = lims(2,1),lims(2,2)
                phys = self%comp_addr_phys(h,k)
                if( l_hp )then
                    hpa  = real(h*h) * hp_halfinvsigsq(1) + real(k*k) * hp_halfinvsigsq(2)
                    self%cmat(phys(1),phys(2),1) = self%cmat(phys(1),phys(2),1) * (1.0-exp(-hpa))
                endif
                if( l_lp )then
                    lpa  = real(h*h) * lp_halfinvsigsq(1) + real(k*k) * lp_halfinvsigsq(2)
                    self%cmat(phys(1),phys(2),1) = self%cmat(phys(1),phys(2),1) * exp(-lpa)
                endif
            enddo
        enddo
        !$omp end parallel do
    end subroutine bpgau2D

    module subroutine bpgau3D( self, hp, lp )
        class(image), intent(inout) :: self
        real,         intent(in)    :: hp, lp
        real    :: hp_fwhm(3), hp_halfinvsigsq(3), hpa
        real    :: lp_fwhm(3), lp_halfinvsigsq(3), lpa
        integer :: phys(3), lims(3,2), h,k,l
        logical :: l_hp, l_lp
        if(.not.self%ft) THROW_HARD('Input image must be in the reciprocal domain')
        if(.not.self%is_3d()) THROW_HARD('Input image must be three-dimensional')
        lims = self%fit%loop_lims(2)
        l_hp = .false.
        if( hp > TINY )then
            l_hp = .true.
            hp_fwhm         = hp / self%smpd / real(self%ldim)
            hp_halfinvsigsq = 0.5 * (PI * 2.0 * hp_fwhm / 2.35482)**2
        endif
        l_lp = .false.
        if( lp > TINY )then
            l_lp = .true.
            lp_fwhm         = lp / self%smpd / real(self%ldim)
            lp_halfinvsigsq = 0.5 * (PI * 2.0 * lp_fwhm / 2.35482)**2
        endif
        !$omp parallel do collapse(3) schedule(static) default(shared) proc_bind(close)&
        !$omp private(h,k,l,hpa,lpa,phys)
        do h = lims(1,1),lims(1,2)
            do k = lims(2,1),lims(2,2)
                do l = lims(3,1),lims(3,2)
                    phys = self%comp_addr_phys(h,k,l)
                    if( l_hp )then
                        hpa  = sum(hp_halfinvsigsq * real([h,k,l]**2))
                        self%cmat(phys(1),phys(2),phys(3)) =&
                            &self%cmat(phys(1),phys(2),phys(3)) * (1.0-exp(-hpa))
                    endif
                    if( l_lp )then
                        lpa  = sum(lp_halfinvsigsq * real([h,k,l]**2))
                        self%cmat(phys(1),phys(2),phys(3)) =&
                            &self%cmat(phys(1),phys(2),phys(3)) * exp(-lpa)
                    endif
                enddo
            enddo
        enddo
        !$omp end parallel do
    end subroutine bpgau3D

    module subroutine tophat( self, shell, halfwidth )
        class(image),   intent(inout) :: self
        integer,        intent(in)    :: shell
        real, optional, intent(in)    :: halfwidth
        integer :: h, k, l, lims(3,2), phys(3)
        logical :: didft
        real    :: freq, hplim_freq, lplim_freq, hwdth
        hwdth = 0.5
        if( present(halfwidth) ) hwdth = halfwidth
        didft = .false.
        if( .not. self%ft )then
            call self%fft()
            didft = .true.
        endif
        hplim_freq = max(0., real(shell) - hwdth)
        lplim_freq = real(shell) + hwdth
        lims = self%fit%loop_lims(2)
        if( self%wthreads )then
            !$omp parallel do private(h,k,l,freq,phys) default(shared)&
            !$omp collapse(3) proc_bind(close)
            do h=lims(1,1),lims(1,2)
                do k=lims(2,1),lims(2,2)
                    do l=lims(3,1),lims(3,2)
                        freq = hyp(h,k,l)
                        phys = self%comp_addr_phys([h,k,l])
                        if(freq .lt. hplim_freq) then
                            self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                        else if(freq .gt. lplim_freq) then
                            self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                        endif
                    end do
                end do
            end do
            !$omp end parallel do
        else
            do h=lims(1,1),lims(1,2)
                do k=lims(2,1),lims(2,2)
                    do l=lims(3,1),lims(3,2)
                        freq = hyp(h,k,l)
                        phys = self%comp_addr_phys(h,k,l)
                        if(freq .lt. hplim_freq) then
                            self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                        else if(freq .gt. lplim_freq) then
                            self%cmat(phys(1),phys(2),phys(3)) = cmplx(0.,0.)
                        endif
                    end do
                end do
            end do
        endif
        if( didft ) call self%ifft()
    end subroutine tophat

    module subroutine phase_rand( self, lp, phase_key )
        use simple_rnd, only: rnd_keyed
        class(image),            intent(inout) :: self
        real,                    intent(in)    :: lp
        type(rnd_key), optional, intent(in)    :: phase_key
        real, parameter :: errfrac = 0.5
        type(rnd_key) :: coefficient_key
        integer       :: h,k,l,phys(3),lims(3,2)
        logical       :: didft
        real          :: freq,lp_freq, amp,phase
        didft = .false.
        if( .not. self%ft )then
            call self%fft()
            didft = .true.
        endif
        lp_freq = real(self%fit%get_find(1,lp)) ! assuming square 4 now
        lims    = self%fit%loop_lims(2)
        !$omp parallel do collapse(3) default(shared) private(h,k,l,freq,phys,amp,phase,coefficient_key)&
        !$omp schedule(static) proc_bind(close)
        do h=lims(1,1),lims(1,2)
            do k=lims(2,1),lims(2,2)
                do l=lims(3,1),lims(3,2)
                    freq = hyp(h,k,l)
                    if(freq .gt. lp_freq)then
                        phys  = self%fit%comp_addr_phys(h,k,l)
                        amp   = mycabs(self%cmat(phys(1),phys(2),phys(3)))
                        if( present(phase_key) )then
                            coefficient_key           = phase_key
                            coefficient_key%iteration = h
                            coefficient_key%particle  = k
                            coefficient_key%ordinal   = l
                            phase = real(rnd_keyed(coefficient_key) * real(TWOPI,dp))
                        else
                            phase = ran3() * TWOPI
                        endif
                        self%cmat(phys(1),phys(2),phys(3)) = amp * cmplx(cos(phase), sin(phase))
                    endif
                end do
            end do
        end do
        !$omp end parallel do
        if( didft ) call self%ifft()
    end subroutine phase_rand

    module subroutine real_space_filter( self, winsz, which )
        class(image),     intent(inout) :: self
        integer,          intent(in)    :: winsz
        character(len=*), intent(in)    :: which
        real, allocatable :: pixels(:), wfvals(:), win(:,:)
        integer               :: n, i, j, k, cnt, npix
        real                  :: rn, wfun(-winsz:winsz), norm, avg, sdev
        type(winfuns)         :: fwin
        character(len=STDLEN) :: wstr
        type(image)           :: img_filt
        ! check the number of pixels in window
        if( self%is_3d() )then
            npix = (2*winsz+1)**3
        else
            npix = (2*winsz+1)**2
        endif
        pixels = self%win2arr(1, 1, 1, winsz)
        n = size(pixels)
        rn = real(n)
        allocate(wfvals(n))
        ! make the window function
        wstr = 'bman'
        fwin = winfuns(wstr, real(WINSZ), 1.0)
        ! sample the window function
        do i=-winsz,winsz
            wfun(i) = fwin%eval_apod(real(i))
        end do
        ! memoize wfun vals & normalisation constant
        norm = 0.
        cnt  = 0
        if( self%ldim(3) == 1 )then
            do i=-winsz,winsz
                do j=-winsz,winsz
                    cnt = cnt + 1
                    wfvals(cnt) = wfun(i) * wfun(j)
                    norm = norm + wfvals(cnt)
                end do
            end do
        else
            if (which == 'bman')then
                do i=-winsz,winsz
                    do j=-winsz,winsz
                        do k=-winsz,winsz
                            cnt = cnt + 1
                            wfvals(cnt) = wfun(i) * wfun(j) * wfun(k)
                            norm = norm + wfvals(cnt)
                        end do
                    end do
                end do
            else
                !$omp parallel do collapse(3) default(shared) private(i,j,k) schedule(static) proc_bind(close)&
                !$omp reduction(+:norm)
                do i=-winsz,winsz
                    do j=-winsz,winsz
                        do k=-winsz,winsz
                            norm = norm + wfun(i) * wfun(j) * wfun(k)
                        end do
                    end do
                end do
                !$omp end parallel do
            endif
        endif
        ! make the output image
        call img_filt%new(self%ldim, self%smpd, wthreads=self%wthreads)
        ! filter
        if( self%ldim(3) == 1 )then
            select case(which)
                case('median')
                    ! 64 spare values a window keep each thread's window off the cache lines of its neighbours', which
                    ! the hardware fetches in pairs
                    allocate(win((2*winsz+1)**2+64,omp_get_max_threads()))
                    call median2D_kernel(self%ldim(1), self%ldim(2), winsz, self%rmat(:self%ldim(1),:self%ldim(2),1),&
                        &img_filt%rmat(:self%ldim(1),:self%ldim(2),1), win)
                case('average')
                    call box_mean_cyclic(self%rmat(:self%ldim(1),:self%ldim(2),1), winsz,&
                        &img_filt%rmat(:self%ldim(1),:self%ldim(2),1))
                case('stdev')
                    !$omp parallel do collapse(2) default(shared) private(i,j,pixels,avg,sdev) schedule(static) proc_bind(close)
                    do i=1,self%ldim(1)
                        do j=1,self%ldim(2)
                            pixels = self%win2arr(i, j, 1, winsz)
                            call avg_sdev(pixels, avg, sdev)
                            img_filt%rmat(i,j,1) = sdev
                        end do
                    end do
                    !$omp end parallel do
                case('bman')
                    !$omp parallel do collapse(2) default(shared) private(i,j,pixels) schedule(static) proc_bind(close)
                    do i=1,self%ldim(1)
                        do j=1,self%ldim(2)
                            pixels = self%win2arr(i, j, 1, winsz)
                            img_filt%rmat(i,j,1) = sum(pixels * wfvals) / norm
                        end do
                    end do
                    !$omp end parallel do
                case('NLmean')
                    call self%NLmean2D()
                    img_filt%rmat = self%rmat
                case DEFAULT
                    THROW_HARD('unknown filter type; real_space_filter')
            end select
        else !3D
            select case(which)
                case('median')
                    !$omp parallel do collapse(3) default(shared) private(i,j,k,pixels) schedule(static) proc_bind(close)
                    do i=1,self%ldim(1)
                        do j=1,self%ldim(2)
                            do k=1,self%ldim(3)
                                pixels = self%win2arr(i, j, k, winsz)
                                img_filt%rmat(i,j,k) = median_nocopy(pixels)
                            end do
                        end do
                    end do
                    !$omp end parallel do
                case('average')
                    !$omp parallel do collapse(3) default(shared) private(i,j,k,pixels) !schedule(static) proc_bind(close)
                    do i=1,self%ldim(1)
                        do j=1,self%ldim(2)
                            do k=1,self%ldim(3)
                                pixels = self%win2arr(i, j, k, winsz)
                                img_filt%rmat(i,j,k) = sum(pixels)/rn
                            end do
                        end do
                    end do
                    !$omp end parallel do
                case('stdev')
                    !$omp parallel do collapse(3) default(shared) private(i,j,k,pixels,avg,sdev) schedule(static) proc_bind(close)
                    do i=1,self%ldim(1)
                        do j=1,self%ldim(2)
                            do k=1,self%ldim(3)
                                pixels = self%win2arr(i, j, k, winsz)
                                call avg_sdev(pixels, avg, sdev)
                                img_filt%rmat(i,j,k) = sdev
                            end do
                        end do
                    end do
                    !$omp end parallel do
                case('bman')
                    !$omp parallel do collapse(3) default(shared) private(i,j,k,pixels) schedule(static) proc_bind(close)
                    do i=1,self%ldim(1)
                        do j=1,self%ldim(2)
                            do k=1,self%ldim(3)
                                pixels = self%win2arr(i, j, k, winsz)
                                img_filt%rmat(i,j,k) = sum(pixels * wfvals) / norm
                            end do
                        end do
                    end do
                    !$omp end parallel do
                case DEFAULT
                    THROW_HARD('unknown filter type; real_space_filter')
            end select
        endif
        call self%copy(img_filt)
        call img_filt%kill()
    end subroutine real_space_filter

    ! The mean of src over the square window of half-width hw around every pixel, src taken as periodic: running
    ! sums in double precision along the first index, then along the second, so a pixel's cost does not grow with
    ! the window. One thread: a pixel's bits do not depend on the team
    subroutine box_mean_cyclic( src, hw, dst )
        real,    intent(in)  :: src(:,:)
        integer, intent(in)  :: hw
        real,    intent(out) :: dst(:,:)
        real(dp), allocatable :: rowsums(:,:), colsums(:)
        real(dp) :: s, rn
        integer  :: nx, ny, i, j, d
        nx = size(src,1)
        ny = size(src,2)
        rn = real(2*hw+1,dp)**2
        allocate(rowsums(nx,ny), colsums(nx))
        do j = 1,ny
            s = 0._dp
            do d = -hw,hw
                s = s + real(src(1+modulo(d,nx),j),dp)
            end do
            rowsums(1,j) = s
            do i = 2,nx
                s = s + real(src(1+modulo(i+hw-1,nx),j),dp) - real(src(1+modulo(i-hw-2,nx),j),dp)
                rowsums(i,j) = s
            end do
        end do
        colsums = 0._dp
        do d = -hw,hw
            colsums = colsums + rowsums(:,1+modulo(d,ny))
        end do
        dst(:,1) = real(colsums/rn)
        do j = 2,ny
            colsums  = colsums + rowsums(:,1+modulo(j+hw-1,ny)) - rowsums(:,1+modulo(j-hw-2,ny))
            dst(:,j) = real(colsums/rn)
        end do
    end subroutine box_mean_cyclic

    module function hannw( self, oshoot_in ) result( w )
        class(image), intent(inout)        :: self
        real,         intent(in), optional :: oshoot_in
        real, allocatable :: w(:)
        integer               :: lims(3,2), k, kmax, maxl
        type(winfuns)         :: wfuns
        character(len=STDLEN) :: wstr
        real                  :: oshoot
        oshoot = 0.3
        if( present(oshoot_in) ) oshoot = oshoot_in
        lims = self%loop_lims(2)
        maxl = maxval(lims)
        kmax = maxl+int(oshoot*real(maxl))
        allocate( w(kmax) )
        wstr = 'hann'
        wfuns = winfuns(wstr, real(kmax), 2.)
        do k=1,kmax
            w(k) = wfuns%eval_apod(real(k))
        end do
    end function hannw

    module subroutine apply_bfac( self, b )
        class(image), intent(inout) :: self
        real,         intent(in)    :: b
        integer :: i,j,k,phys(3),lims(3,2)
        real    :: wght, res
        logical :: didft
        didft = .false.
        if( .not. self%ft )then
            call self%fft()
            didft = .true.
        endif
        lims = self%fit%loop_lims(2)
        if( self%wthreads )then
            !$omp parallel do collapse(3) default(shared) proc_bind(close)&
            !$omp private(k,j,i,res,phys,wght) schedule(static)
            do k=lims(3,1),lims(3,2)
                do j=lims(2,1),lims(2,2)
                    do i=lims(1,1),lims(1,2)
                        res = sqrt(real(k*k+j*j+i*i))/(real(self%ldim(1))*self%smpd) ! assuming square dimensions
                        phys = self%fit%comp_addr_phys(i,j,k)
                        wght = max(0.,exp(-(b/4.)*res*res))
                        self%cmat(phys(1),phys(2),phys(3)) = self%cmat(phys(1),phys(2),phys(3))*wght
                    end do
                end do
            end do
            !$omp end parallel do
        else
            do k=lims(3,1),lims(3,2)
                do j=lims(2,1),lims(2,2)
                    do i=lims(1,1),lims(1,2)
                        res = sqrt(real(k*k+j*j+i*i))/(real(self%ldim(1))*self%smpd) ! assuming square dimensions
                        phys = self%fit%comp_addr_phys(i,j,k)
                        wght = max(0.,exp(-(b/4.)*res*res))
                        self%cmat(phys(1),phys(2),phys(3)) = self%cmat(phys(1),phys(2),phys(3))*wght
                    end do
                end do
            end do
        endif
        if( didft ) call self%ifft()
    end subroutine apply_bfac

    module subroutine apply_filter_single( self, filter )
        class(image), intent(inout) :: self
        real,         intent(in)    :: filter(:)
        integer :: nyq, sh, logi(3), a,b,c
        logical :: didft
        real    :: fwght, wzero
        nyq = size(filter)
        didft = .false.
        if( .not. self%ft )then
            call self%fft()
            didft = .true.
        endif
        wzero = maxval(filter)
        ! The filter is apply following this sequence:
        ! 1. cycle through the indices of physical complex array
        !$omp parallel do collapse(3) default(shared) private(logi,a,b,c,sh,fwght)&
        !$omp schedule(static) proc_bind(close)
        do c = 1,self%array_shape(3)
            do b = 1,self%array_shape(2)
                do a = 1,self%array_shape(1)
                    ! 2. map each pixel/voxel to the corresponding Fourier address indices
                    logi = self%fit%comp_addr_logi(a,b,c)
                    ! 3. calculate the shell from these h,k,l
                    sh   = nint(sqrt(real(dot_product(logi,logi))))
                    ! 4. derive filter value from this shell
                    if( sh > nyq )then
                        fwght = 0.
                    else if( sh == 0 )then
                        fwght = wzero
                    else
                        fwght = filter(sh)
                    endif
                    ! 5. multiply pixel/voxel by the corresponding filter shell value
                    self%cmat(a,b,c) = fwght * self%cmat(a,b,c)
                end do
            end do
        end do
        !$omp end parallel do
        if( didft ) call self%ifft()
    end subroutine apply_filter_single

    module subroutine apply_filter_pair( self, self2, filter )
        class(image), intent(inout) :: self, self2
        real,         intent(in)    :: filter(:)
        integer :: nyq, sh, logi(3), a, b, c
        logical :: didft_self, didft_self2
        real    :: fwght, wzero
        if( .not.(self.eqdims.self2) ) THROW_HARD('images to be filtered need to have same dimensions; apply_filter_pair')
        nyq = size(filter)
        didft_self  = .false.
        didft_self2 = .false.
        if( .not. self%ft )then
            call self%fft()
            didft_self = .true.
        endif
        if( .not. self2%ft )then
            call self2%fft()
            didft_self2 = .true.
        endif
        wzero = maxval(filter)
        !$omp parallel do collapse(3) default(shared) private(logi,a,b,c,sh,fwght)&
        !$omp schedule(static) proc_bind(close)
        do c = 1,self%array_shape(3)
            do b = 1,self%array_shape(2)
                do a = 1,self%array_shape(1)
                    logi = self%fit%comp_addr_logi(a,b,c)
                    sh   = nint(sqrt(real(dot_product(logi,logi))))
                    if( sh > nyq )then
                        fwght = 0.
                    else if( sh == 0 )then
                        fwght = wzero
                    else
                        fwght = filter(sh)
                    endif
                    self%cmat(a,b,c)  = fwght * self%cmat(a,b,c)
                    self2%cmat(a,b,c) = fwght * self2%cmat(a,b,c)
                end do
            end do
        end do
        !$omp end parallel do
        if( didft_self )  call self%ifft()
        if( didft_self2 ) call self2%ifft()
    end subroutine apply_filter_pair

    module subroutine apply_filter_serial( self, filter )
        class(image), intent(inout) :: self
        real,         intent(in)    :: filter(:)
        integer :: nyq, sh, logi(3), a,b,c
        real    :: fwght, wzero
        nyq   = size(filter)
        wzero = maxval(filter)
        do c = 1,self%array_shape(3)
            do b = 1,self%array_shape(2)
                do a = 1,self%array_shape(1)
                    logi = self%fit%comp_addr_logi(a,b,c)
                    sh   = nint(sqrt(real(dot_product(logi,logi))))
                    if( sh > nyq )then
                        fwght = 0.
                    else if( sh == 0 )then
                        fwght = wzero
                    else
                        fwght = filter(sh)
                    endif
                    self%cmat(a,b,c) = fwght * self%cmat(a,b,c)
                end do
            end do
        end do
    end subroutine apply_filter_serial

    ! don't touch default parameters here. This routine is being actively used
    module subroutine NLmean2D( self, msk, sdev_noise, patch_size, search_radius, gaussian_patch )
        class(image),      intent(inout) :: self
        real,    optional, intent(in)    :: msk
        integer, optional, intent(in)    :: patch_size, search_radius
        real,    optional, intent(in)    :: sdev_noise
        logical, optional, intent(in)    :: gaussian_patch
        real,    allocatable :: patch_weights(:,:), xpad(:,:), pmeans(:,:), dsq(:,:), wsum(:,:), wacc(:,:)
        integer, parameter   :: DEFAULT_PATCH_SIZE    = 3  ! current default
        integer, parameter   :: DEFAULT_SEARCH_RADIUS = 10 ! current default, gives a 21x21 search box
        real    :: sigma, mmsk, patch_sigma
        integer :: i, j, nx, ny, pad, patch_rad, patch_sz, search_rad, npatch
        logical :: l_gaussian_patch
        if( self%is_3d() ) THROW_HARD('2D images only; NLmean2D')
        if( self%ft )      THROW_HARD('Real space only;NLmean2D')
        patch_sz  = DEFAULT_PATCH_SIZE
        search_rad = DEFAULT_SEARCH_RADIUS
        l_gaussian_patch = .false.
        if( present(patch_size) )      patch_sz   = patch_size
        if( present(search_radius) )   search_rad = search_radius
        if( present(gaussian_patch) )  l_gaussian_patch = gaussian_patch
        if( patch_sz < 1 .or. mod(patch_sz,2) == 0 ) THROW_HARD('patch_size must be a positive odd integer; NLmean2D')
        if( search_rad < 0 ) THROW_HARD('search_radius must be non-negative; NLmean2D')
        patch_rad = patch_sz / 2
        npatch    = patch_sz * patch_sz
        allocate(patch_weights(-patch_rad:patch_rad,-patch_rad:patch_rad), source=1.)
        if( l_gaussian_patch )then
            ! Gaussian radial patch support (NLM-SAP family); see Deledalle, Duval &
            ! Salmon, "Non-Local Methods with Shape-Adaptive Patches", JMIV (2012).
            ! Setting the standard deviation to the patch radius gives every patch
            ! size the same relative profile without another public tuning parameter.
            patch_sigma = max(real(patch_rad), 1.)
            do j = -patch_rad,patch_rad
                do i = -patch_rad,patch_rad
                    patch_weights(i,j) = exp(-0.5 * real(i**2 + j**2) / patch_sigma**2.)
                enddo
            enddo
            ! Preserve the uniform-patch SSD scale so the established h=4*sigma
            ! bandwidth remains comparable when Gaussian weighting is enabled.
            patch_weights = patch_weights * real(npatch) / sum(patch_weights)
        endif
        mmsk      = real(minval(self%ldim(1:2))) / 2. - real(patch_sz)
        if( present(msk) ) mmsk = msk
        if( present(sdev_noise) )then
            if( sdev_noise > SMALL )then
                sigma = sdev_noise
            else
                sigma = self%noisesdev(mmsk) ! estimation of noise
            endif
        else
            sigma = self%noisesdev(mmsk) ! estimation of noise
        endif
        if( sigma <= SMALL ) return
        nx  = self%ldim(1)
        ny  = self%ldim(2)
        pad = search_rad + patch_rad
        allocate(xpad(1-pad:nx+pad,1-pad:ny+pad), pmeans(1-search_rad:nx+search_rad,1-search_rad:ny+search_rad),&
            &dsq(1-patch_rad:nx+patch_rad,1-patch_rad:ny+patch_rad), wsum(nx,ny), wacc(nx,ny))
        call nlmean2D_kernel(nx, ny, patch_rad, search_rad, patch_weights, sigma, self%rmat(:nx,:ny,1), xpad, pmeans,&
            &dsq, wsum, wacc)
    end subroutine NLmean2D

    ! Non-local means of x (nx x ny) with patches weighted by pweights in a window of search_rad: for each offset, in one
    ! order, passes over the image (squared differences, their patch sums, the gated weights, the two sums); a thread
    ! takes whole rows, so a pixel does not depend on the team. The arrays after x are the caller's work
    module subroutine nlmean2D_kernel( nx, ny, patch_rad, search_rad, pweights, sigma, x, xpad, pmeans, dsq, wsum,&
        &wacc )
        integer, intent(in)    :: nx, ny, patch_rad, search_rad
        real,    intent(in)    :: pweights(-patch_rad:patch_rad,-patch_rad:patch_rad)
        real,    intent(in)    :: sigma                    ! the noise's standard deviation; at most SMALL leaves x as it is
        real,    intent(inout) :: x(:,:)                   ! (nx, ny)
        real,    intent(out)   :: xpad(1-patch_rad-search_rad:nx+patch_rad+search_rad,&
                                       &1-patch_rad-search_rad:ny+patch_rad+search_rad) ! x, its margin reflected
        real,    intent(out)   :: pmeans(1-search_rad:nx+search_rad,1-search_rad:ny+search_rad) ! the patches' means
        real,    intent(out)   :: dsq(1-patch_rad:nx+patch_rad,1-patch_rad:ny+patch_rad) ! an offset's differences
        real,    intent(out)   :: wsum(nx,ny), wacc(nx,ny) ! the weights and the weighted values summed
        real, parameter   :: H_NSIGMA = 4., MEAN_GATE_NSIGMA = 3., MIN_WEIGHT = 1.e-3
        real, allocatable :: ssd(:,:) ! (nx, team): a thread's row of patch distances
        real    :: pw_sum, h_sq, mean_gate, noise_bias, w
        integer :: pad, nthr, ithr, m, n, i, j, a, b
        if( sigma <= SMALL ) return
        pad    = search_rad + patch_rad
        pw_sum = sum(pweights)
        h_sq   = (H_NSIGMA * sigma)**2
        ! the difference of two weighted patch means has the variance 2*sigma**2*sum(w**2)/sum(w)**2
        mean_gate  = MEAN_GATE_NSIGMA * sqrt(2.0 * sum(pweights**2)) * sigma / pw_sum
        noise_bias = 2. * sigma**2 * pw_sum
        nthr = 1
        !$ nthr = omp_get_max_threads()
        allocate(ssd(nx,nthr))
        !$omp parallel default(shared) private(ithr,m,n,i,j,a,b,w) proc_bind(close)
        ithr = 1
        !$ ithr = omp_get_thread_num() + 1
        !$omp do schedule(static)
        do n = 1-pad,ny+pad
            do m = 1-pad,nx+pad
                xpad(m,n) = x(reflect_ind(m, nx), reflect_ind(n, ny))
            enddo
        enddo
        !$omp end do
        !$omp do schedule(static)
        do n = 1-search_rad,ny+search_rad
            pmeans(:,n) = 0.
            do b = -patch_rad,patch_rad
                do a = -patch_rad,patch_rad
                    pmeans(:,n) = pmeans(:,n) + pweights(a,b) * xpad(1-search_rad+a:nx+search_rad+a,n+b)
                enddo
            enddo
            pmeans(:,n) = pmeans(:,n) / pw_sum
        enddo
        !$omp end do
        !$omp do schedule(static)
        do n = 1,ny
            wsum(:,n) = 0.
            wacc(:,n) = 0.
        enddo
        !$omp end do
        do j = -search_rad,search_rad
            do i = -search_rad,search_rad
                !$omp do schedule(static)
                do n = 1-patch_rad,ny+patch_rad
                    dsq(:,n) = (xpad(1-patch_rad:nx+patch_rad,n) - xpad(1-patch_rad+i:nx+patch_rad+i,n+j))**2
                enddo
                !$omp end do
                !$omp do schedule(static)
                do n = 1,ny
                    ssd(:,ithr) = 0.
                    do b = -patch_rad,patch_rad
                        do a = -patch_rad,patch_rad
                            ssd(:,ithr) = ssd(:,ithr) + pweights(a,b) * dsq(1+a:nx+a,n+b)
                        enddo
                    enddo
                    do m = 1,nx
                        w = exp(-max(ssd(m,ithr) - noise_bias, 0.) / h_sq)
                        w = merge(w, 0., w >= MIN_WEIGHT)
                        w = merge(w, 0., abs(pmeans(m,n) - pmeans(m+i,n+j)) <= mean_gate)
                        wsum(m,n) = wsum(m,n) + w
                        wacc(m,n) = wacc(m,n) + w * xpad(m+i,n+j)
                    enddo
                enddo
                !$omp end do
            enddo
        enddo
        !$omp do schedule(static)
        do n = 1,ny
            do m = 1,nx
                if( wsum(m,n) > 1.e-7 ) x(m,n) = wacc(m,n) / wsum(m,n)
            enddo
        enddo
        !$omp end do
        !$omp end parallel

    contains

        pure integer function reflect_ind( ind, n ) result( rind )
            integer, intent(in) :: ind, n
            if( n <= 1 )then
                rind = 1
                return
            endif
            rind = ind
            do while( rind < 1 .or. rind > n )
                if( rind < 1 )then
                    rind = 2 - rind
                else
                    rind = 2 * n - rind
                endif
            enddo
        end function reflect_ind

    end subroutine nlmean2D_kernel

    ! The median of the (2*winsz+1)**2 window around every pixel of x, x taken as periodic; win(:,ithr) holds a
    ! thread's window, so a pixel's value does not depend on the team
    module subroutine median2D_kernel( nx, ny, winsz, x, xfilt, win )
        integer, intent(in)    :: nx, ny, winsz
        real,    intent(in)    :: x(nx,ny)
        real,    intent(out)   :: xfilt(nx,ny)
        real,    intent(inout) :: win(:,:) ! ((2*winsz+1)**2 or more, team)
        integer, allocatable :: cyc1(:), cyc2(:)
        integer :: nthr, ithr, i, j, s, t, cnt
        nthr = 1
        !$ nthr = omp_get_max_threads()
        if( size(win,1) < (2*winsz+1)**2 .or. size(win,2) < nthr )then
            THROW_HARD('window buffers too small for the window or the team; median2D_kernel')
        endif
        allocate(cyc1(1-winsz:nx+winsz), cyc2(1-winsz:ny+winsz))
        do i = 1-winsz,nx+winsz
            cyc1(i) = cyci_1d_static(nx, i)
        end do
        do j = 1-winsz,ny+winsz
            cyc2(j) = cyci_1d_static(ny, j)
        end do
        !$omp parallel do schedule(static) default(shared) private(j,ithr,i,s,t,cnt) proc_bind(close)
        do j = 1,ny
            ithr = 1
            !$ ithr = omp_get_thread_num() + 1
            do i = 1,nx
                cnt = 0
                do s = i-winsz,i+winsz
                    do t = j-winsz,j+winsz
                        cnt = cnt + 1
                        win(cnt,ithr) = x(cyc1(s),cyc2(t))
                    end do
                end do
                xfilt(i,j) = median_nocopy(win(:cnt,ithr))
            end do
        end do
        !$omp end parallel do
    end subroutine median2D_kernel

    module subroutine NLmean2D_eo( even, odd, avg )
        class(image), intent(inout) :: even, odd, avg
        real,    allocatable :: rmat_pad(:,:), rmat_threads(:,:,:,:)
        integer, parameter   :: DIM_SW  = 1
        integer, parameter   :: CFR_BOX = 3
        type(image) :: noise, noise_var
        real        :: exponentials(-CFR_BOX:CFR_BOX,-CFR_BOX:CFR_BOX), sw_px(DIM_SW,DIM_SW)
        real        :: z, pix_avg, sigma2t2
        integer     :: i, j, m, n, pad, ithr, nthr_team
        if( even%is_3d() ) THROW_HARD('2D images only; NLmean2D_eo')
        if( even%ft )      THROW_HARD('Real space only;NLmean2D_eo')
        call noise%copy(even)
        call noise%subtr(odd)
        call noise%loc_var(noise_var)
        call noise_var%norm([5.,2.])
        call avg%copy(even)
        call avg%add(odd)
        call avg%mul(0.5)
        pad     = CFR_BOX + 2
        pix_avg = sum(avg%rmat(:avg%ldim(1),:avg%ldim(2),1)) / real(product(avg%ldim))
        nthr_team = 1 ! one sum per thread of the team in use
        !$ nthr_team = omp_get_max_threads()
        allocate(rmat_threads(nthr_team,avg%ldim(1),avg%ldim(2),1),   source=0.)
        allocate(rmat_pad(-pad:avg%ldim(1)+pad,-pad:avg%ldim(2)+pad), source=pix_avg)
        rmat_pad(1:avg%ldim(1),1:avg%ldim(2)) = avg%rmat(1:avg%ldim(1),1:avg%ldim(2),1)
        do n = 1,avg%ldim(2)
            do m = 1,avg%ldim(1)
                ithr         = omp_get_thread_num() + 1
                sw_px        = rmat_pad(m:m+DIM_SW-1,n:n+DIM_SW-1)
                exponentials = 0.
                sigma2t2     = 2. * noise_var%rmat(m,n,1)
                do j = -CFR_BOX,CFR_BOX
                    do i = -CFR_BOX,CFR_BOX
                        exponentials(i,j) = &
                            & exp( -sum( (sw_px - rmat_pad(m+i:m+i+DIM_SW-1, n+j:n+j+DIM_SW-1))**2. )/sigma2t2) ! Euclidean norm
                    enddo
                enddo
                z = sum(exponentials)
                if( z < 0.0000001 ) cycle
                rmat_threads(ithr,m,n,1) = sum(exponentials * rmat_pad(m-CFR_BOX:m+CFR_BOX,n-CFR_BOX:n+CFR_BOX)) / z
            enddo
        enddo
        avg%rmat(:avg%ldim(1),:avg%ldim(2),:avg%ldim(3)) = sum(rmat_threads, dim=1)
        call noise%kill
        call noise_var%kill
    end subroutine NLmean2D_eo

    module subroutine NLmean3D( self, msk, sdev_noise )
        class(image),   intent(inout) :: self
        real, optional, intent(in)    :: msk
        real, optional, intent(in)    :: sdev_noise
        real,    allocatable :: rmat_pad(:,:,:), rmat_threads(:,:,:,:)
        integer, parameter   :: DIM_SW  = 3
        integer, parameter   :: CFR_BOX = 10 ! as suggested in the paper, use a box 21x21
        real    :: exponentials(-CFR_BOX:CFR_BOX,-CFR_BOX:CFR_BOX,-CFR_BOX:CFR_BOX), sw_px(DIM_SW,DIM_SW,DIM_SW)
        real    :: z, sigma, h, h_sq, mmsk, avg
        integer :: i, j, k, m, n, o, pad, ithr, nthr_team
        if( self%is_2d() ) THROW_HARD('3D images only; NLmean3D')
        if( self%ft )      THROW_HARD('Real space only; 3DNLmean3D')
        mmsk = real(self%ldim(1)) / 2. - real(DIM_SW)
        if( present(msk) ) mmsk = msk
        if( present(sdev_noise) )then
            if( sdev_noise > SMALL )then
                sigma = sdev_noise
            else
                sigma = self%noisesdev(mmsk) ! estimation of noise
            endif
        else
            sigma = self%noisesdev(mmsk) ! estimation of noise
        endif
        pad  = CFR_BOX + 2
        h    = 4.*sigma
        h_sq = h**2.
        avg  = sum(self%rmat(:self%ldim(1),:self%ldim(2),:self%ldim(3))) / real(product(self%ldim))
        nthr_team = 1 ! one sum per thread of the team in use
        !$ nthr_team = omp_get_max_threads()
        allocate(rmat_threads(nthr_team,self%ldim(1),self%ldim(2),self%ldim(3)), source=0.)
        allocate(rmat_pad(-pad:self%ldim(1)+pad,-pad:self%ldim(2)+pad,-pad:self%ldim(3)+pad), source=avg)
        rmat_pad(1:self%ldim(1),1:self%ldim(2),1:self%ldim(3)) = self%rmat(1:self%ldim(1),1:self%ldim(2),1:self%ldim(3))
        !$omp parallel do schedule(static) default(shared) private(m,n,o,ithr,sw_px,exponentials,i,j,k,z)&
        !$omp proc_bind(close) firstprivate(rmat_pad) collapse(3)
        do o = 1, self%ldim(3)
            do n = 1, self%ldim(2)
                do m = 1, self%ldim(1)
                    ithr  = omp_get_thread_num() + 1
                    sw_px = rmat_pad(m:m+DIM_SW-1,n:n+DIM_SW-1,o:o+DIM_SW-1)
                    exponentials = 0.
                    do k = -CFR_BOX,CFR_BOX
                        do j = -CFR_BOX,CFR_BOX
                            do i = -CFR_BOX,CFR_BOX
                                exponentials(i,j,k) = &
                                    & exp(-sum((sw_px - rmat_pad(m+i:m+i+DIM_SW-1,n+j:n+j+DIM_SW-1,o+k:o+k+DIM_SW-1))**2.)/h_sq) ! euclidean norm
                            enddo
                        enddo
                    enddo
                    z = sum(exponentials)
                    if( z < 0.0000001 ) cycle
                    rmat_threads(ithr,m,n,o) = sum(exponentials * rmat_pad(m-CFR_BOX:m+CFR_BOX,n-CFR_BOX:n+CFR_BOX,o-CFR_BOX:o+CFR_BOX)) / z
                enddo
            enddo
        enddo
        !$omp end parallel do
        self%rmat(:self%ldim(1),:self%ldim(2),:self%ldim(3)) = sum(rmat_threads, dim=1)
    end subroutine NLmean3D

    module subroutine NLmean3D_eo( even, odd, avg )
        class(image), intent(inout) :: even, odd, avg
        real,    allocatable :: rmat_pad(:,:,:), rmat_threads(:,:,:,:)
        integer, parameter   :: DIM_SW  = 1
        integer, parameter   :: CFR_BOX = 3
        type(image) :: noise, noise_var
        real        :: exponentials(-CFR_BOX:CFR_BOX,-CFR_BOX:CFR_BOX,-CFR_BOX:CFR_BOX), sw_px(DIM_SW,DIM_SW,DIM_SW)
        real        :: z, sigma2t2, pixavg
        integer     :: i, j, k, m, n, o, pad, ithr, nthr_team
        if( even%is_2d() ) THROW_HARD('3D images only; NLmean3D_eo')
        if( even%ft )      THROW_HARD('Real space only; 3DNLmean3D_eo')
        call noise%copy(even)
        call noise%subtr(odd)
        call noise%loc_var3D(noise_var)
        call noise_var%norm([5.,2.])
        call avg%copy(even)
        call avg%add(odd)
        call avg%mul(0.5)
        pad     = CFR_BOX + 2
        pixavg  = sum(avg%rmat(:avg%ldim(1),:avg%ldim(2),:avg%ldim(3))) / real(product(avg%ldim))
        nthr_team = 1 ! one sum per thread of the team in use
        !$ nthr_team = omp_get_max_threads()
        allocate(rmat_threads(nthr_team,avg%ldim(1),avg%ldim(2),avg%ldim(3)), source=0.)
        allocate(rmat_pad(-pad:avg%ldim(1)+pad,-pad:avg%ldim(2)+pad,-pad:avg%ldim(3)+pad), source=pixavg)
        rmat_pad(1:avg%ldim(1),1:avg%ldim(2),1:avg%ldim(3)) = avg%rmat(1:avg%ldim(1),1:avg%ldim(2),1:avg%ldim(3))
        !$omp parallel do schedule(static) default(shared) private(m,n,o,ithr,sw_px,exponentials,sigma2t2,i,j,k,z)&
        !$omp proc_bind(close) firstprivate(rmat_pad) collapse(3)
        do o = 1, avg%ldim(3)
            do n = 1, avg%ldim(2)
                do m = 1, avg%ldim(1)
                    ithr         = omp_get_thread_num() + 1
                    sw_px        = rmat_pad(m:m+DIM_SW-1,n:n+DIM_SW-1,o:o+DIM_SW-1)
                    exponentials = 0.
                    sigma2t2     = 2. * noise_var%rmat(m,n,o)
                    do k = -CFR_BOX,CFR_BOX
                        do j = -CFR_BOX,CFR_BOX
                            do i = -CFR_BOX,CFR_BOX
                                exponentials(i,j,k) = &
                                    & exp(-sum((sw_px - rmat_pad(m+i:m+i+DIM_SW-1,n+j:n+j+DIM_SW-1,o+k:o+k+DIM_SW-1))**2.)/sigma2t2) ! euclidean norm
                            enddo
                        enddo
                    enddo
                    z = sum(exponentials)
                    if( z < 0.0000001 ) cycle
                    rmat_threads(ithr,m,n,o) = sum(exponentials * rmat_pad(m-CFR_BOX:m+CFR_BOX,n-CFR_BOX:n+CFR_BOX,o-CFR_BOX:o+CFR_BOX)) / z
                enddo
            enddo
        enddo
        !$omp end parallel do
        avg%rmat(:avg%ldim(1),:avg%ldim(2),:avg%ldim(3)) = sum(rmat_threads, dim=1)
    end subroutine NLmean3D_eo

    module subroutine ICM2D( self, lambda )
        class(image), intent(inout) :: self
        real,         intent(in)    :: lambda
        integer, parameter   :: MAXITS  = 3
        integer, parameter   :: NQUANTA = 256
        real,    allocatable :: prev(:,:)
        real :: transl_tab(NQUANTA)
        if( self%is_3d() ) THROW_HARD('2D images only; ICM')
        if( self%ft )      THROW_HARD('Real space only; ICM')
        call self%quantize_fwd(NQUANTA, transl_tab)
        allocate(prev(self%ldim(1),self%ldim(2)))
        call icm2D_kernel(self%rmat(:self%ldim(1),:self%ldim(2),1), lambda, NQUANTA, MAXITS, prev)
        call self%quantize_bwd(NQUANTA, transl_tab)
    end subroutine ICM2D

    ! nsweeps Jacobi sweeps of ICM on levels 0 to nlevels-1: a pixel takes the first level of least energy
    ! (pix - x)**2/SIGMA2T2 + lambda*sum over its neighbours of (y - x)**2, a convex quadratic in x, compared as a search
    ! over every level compares it but on the levels around its closed minimum. A thread takes whole rows
    module subroutine icm2D_kernel( x, lambda, nlevels, nsweeps, prev )
        real,    intent(inout) :: x(:,:)    ! the levels, in place
        real,    intent(in)    :: lambda
        integer, intent(in)    :: nlevels, nsweeps
        real,    intent(inout) :: prev(:,:) ! work: the levels of the previous sweep
        real,    parameter :: SIGMA2T2 = 10.
        integer, parameter :: WIN      = 2 ! levels searched either side of the closed minimum
        real    :: pix, y, sy, syy, rnsz, emin, energy, xk, diff, xstar
        integer :: nx, ny, isweep, m, n, mm, nn, k, kc, klo, khi, nsz
        ! the potential term stays an exact integer up to 1024 levels, the energy convex for a weight of at least 0
        if( nlevels > 1024 ) THROW_HARD('more than 1024 levels; icm2D_kernel')
        if( lambda < 0. )    THROW_HARD('a negative weight of the neighbours; icm2D_kernel')
        nx = size(x,1)
        ny = size(x,2)
        do isweep = 1,nsweeps
            prev = x
            !$omp parallel do schedule(static) default(shared) proc_bind(close)&
            !$omp private(n,m,mm,nn,pix,y,sy,syy,nsz,rnsz,xstar,kc,klo,khi,k,xk,diff,energy,emin)
            do n = 1,ny
                do m = 1,nx
                    pix = prev(m,n)
                    sy  = 0.
                    syy = 0.
                    nsz = 0
                    do nn = max(1,n-1),min(ny,n+1)
                        do mm = max(1,m-1),min(nx,m+1)
                            if( mm == m .and. nn == n ) cycle
                            y   = prev(mm,nn)
                            sy  = sy  + y
                            syy = syy + y*y
                            nsz = nsz + 1
                        end do
                    end do
                    rnsz  = real(nsz)
                    xstar = (pix / SIGMA2T2 + lambda * sy) / (1. / SIGMA2T2 + lambda * rnsz)
                    kc    = min(nlevels-1, max(0, nint(xstar)))
                    klo   = max(0, kc-WIN)
                    khi   = min(nlevels-1, kc+WIN)
                    xk     = real(klo)
                    diff   = pix - xk
                    emin   = (diff * diff) / SIGMA2T2 + lambda * (syy + rnsz*xk*xk - 2.0*sy*xk)
                    x(m,n) = xk
                    do k = klo+1,khi
                        xk     = real(k)
                        diff   = pix - xk
                        energy = (diff * diff) / SIGMA2T2 + lambda * (syy + rnsz*xk*xk - 2.0*sy*xk)
                        if( emin > energy )then
                            emin   = energy
                            x(m,n) = xk
                        endif
                    end do
                end do
            end do
            !$omp end parallel do
        end do
    end subroutine icm2D_kernel

    module subroutine bs_smooth( self, self_b, self_r, lambda )
        class(image), intent(inout) :: self
        class(image), intent(in)    :: self_b, self_r
        real,         intent(in)    :: lambda
        integer :: c
        c = self%ldim(1)/2 + 1
        self%cmat(1:c,:,:) = self%cmat(1:c,:,:) * (real(self_b%cmat(1:c,:,:))**2 + aimag(self_b%cmat(1:c,:,:))**2)
        self%cmat(1:c,:,:) = self%cmat(1:c,:,:) / (real(self_b%cmat(1:c,:,:))**2 + aimag(self_b%cmat(1:c,:,:))**2 + lambda * self_r%cmat(1:c,:,:))
    end subroutine bs_smooth

    module subroutine bartlett_reg_3D( self, radius )
        use simple_tent_smooth, only: tent_smooth_3d
        class(image), intent(inout) :: self
        integer,      intent(in)    :: radius
        real    :: tmp(self%ldim(1),self%ldim(2),self%ldim(3))
        integer :: nx, ny, nz
        if( self%is_2d() ) THROW_HARD('3D images only; tent_smooth_3D')
        if( self%ft )      THROW_HARD('Real space only; tent_smooth_3D')
        nx = self%ldim(1)
        ny = self%ldim(2)
        nz = self%ldim(3)
        tmp = 0.
        call tent_smooth_3d(self%rmat(:self%ldim(1),:self%ldim(2),:self%ldim(3)), tmp, nx, ny, nz, radius)
    end subroutine bartlett_reg_3D

end submodule simple_image_filt
