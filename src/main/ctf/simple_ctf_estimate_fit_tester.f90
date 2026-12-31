!@descr: unit tests for the micrograph CTF fit (ctf_estimate_fit): planted defocus, astigmatism, gradient and phase recovered; the same numbers for any team
! A noise micrograph under a known transfer function is fitted, with its patches, by one thread and by forced
! teams: every fitted number has to come out with the same bits. The shell average of the resolution estimate is
! compared the same way, with the average in a team's grouping as the plant. A second micrograph has a defocus that
! rises across the field, astigmatism and, in one case, a phase shift that is fitted: the fit and its patches
! recover what was planted. A third has astigmatism as strong as a wide search admits.
submodule (simple_ctf_estimate_fit) simple_ctf_estimate_fit_tester
!$ use omp_lib,        only: omp_set_num_threads
use simple_test_utils, only: assert_true, assert_int, set_fixed_seed
implicit none

real,    parameter :: SMPD = 1.3, DFX = 1.7, DFY = 1.55, ANGAST = 40.
! The planted micrograph: strips of GSTRIP pixels along x, each the same noise field under the transfer function
! of the strip's defocus, which rises by GGRAD microns across the field about GDF; GASTIG microns of astigmatism
! at GANGAST degrees, inside what the fit's tolerance of 0.05 microns admits; white noise of standard deviation
! GNOISE on top
integer, parameter :: GLDIM(3) = [1024,768,1], GBOX = 256, GSTRIP = 64
real,    parameter :: GDF = 1.8, GGRAD = 0.16, GASTIG = 0.06, GANGAST = 40., GPHASE = 0.9, GNOISE = 0.5

contains

    module subroutine run_all_ctf_estimate_fit_tests()
        write(*,'(A)') '**** running all CTF fit tests ****'
        call test_planted_fit(.false.)
        call test_planted_fit(.true.)
        call test_strong_astigmatism()
        call test_fit_any_team()
        call test_shell_average_any_team()
    end subroutine run_all_ctf_estimate_fit_tests

    ! the planted mean defocus at pixel x of the gradient micrograph
    pure real function planted_df( x )
        real, intent(in) :: x
        planted_df = GDF + GGRAD*((x - 1.)/real(GLDIM(1) - 1) - 0.5)
    end function planted_df

    subroutine gradient_micrograph( phshift, mic )
        real,        intent(in)    :: phshift
        type(image), intent(inout) :: mic
        real, pointer :: pmic(:,:,:), pwork(:,:,:)
        type(image)     :: field, work
        type(ctf)       :: tfun
        type(ctfparams) :: parms
        integer         :: istrip, lo, hi
        call set_fixed_seed(20261231)
        call mic%new(GLDIM, SMPD)
        call field%new(GLDIM, SMPD)
        call work%new(GLDIM, SMPD)
        call field%gauran(0., 1.)
        call field%fft
        call memoize_ft_maps(GLDIM, SMPD)
        parms%smpd    = SMPD
        parms%kv      = 300.
        parms%cs      = 2.7
        parms%fraca   = 0.1
        parms%angast  = GANGAST
        parms%phshift = phshift
        tfun = ctf(SMPD, parms%kv, parms%cs, parms%fraca)
        call mic%get_rmat_ptr(pmic)
        do istrip = 1,GLDIM(1)/GSTRIP
            lo = (istrip-1)*GSTRIP + 1
            hi = istrip*GSTRIP
            parms%dfx = planted_df(0.5*real(lo+hi)) + 0.5*GASTIG
            parms%dfy = planted_df(0.5*real(lo+hi)) - 0.5*GASTIG
            call work%copy(field)
            call work%apply_ctf(tfun, 'ctf', parms)
            call work%ifft
            call work%get_rmat_ptr(pwork)
            pmic(lo:hi,:,1) = pwork(lo:hi,:,1)
        enddo
        call work%gauran(0., GNOISE)
        call mic%add(work)
        call field%kill
        call work%kill
    end subroutine gradient_micrograph

    ! The gradient micrograph fitted: the errors of the mean defocus, of the astigmatism's two components (the difference of the defoci times the cosine and the sine of twice
    ! the angle), of the patches' mean defocus at ten places across the field (microns), of the phase (radians),
    ! and how far the difference of the patches' defoci is from the micrograph's at those places (microns);
    ! on_bound is the number of the patches' continuous fits that ended on their bound of rounds
    subroutine planted_errors( l_phase, errs, on_bound )
        logical, intent(in)  :: l_phase
        real,    intent(out) :: errs(5)
        integer, intent(out) :: on_bound
        class(ctf_estimate_fit), allocatable :: fit
        type(image)     :: micrograph
        type(ctfparams) :: parms
        real            :: dfx, dfy, x, y
        integer         :: i, j, on_bound_bins
        call gradient_micrograph(merge(GPHASE, 0., l_phase), micrograph)
        parms%smpd          = SMPD
        parms%kv            = 300.
        parms%cs            = 2.7
        parms%fraca         = 0.1
        parms%dfx           = 0.
        parms%dfy           = 0.
        parms%angast        = 0.
        parms%phshift       = 0.
        parms%l_fit_phshift = l_phase
        allocate(fit)
        call fit%new(micrograph, GBOX, parms, [0.3,5.0], [30.,5.], 0.05, [0.,PI/2.], PI/18.)
        call fit%fit(parms, 50.)
        on_bound_bins = fit%cont_on_bound
        call fit%fit_patches
        errs(1) = abs(0.5*(parms%dfx + parms%dfy) - GDF)
        errs(2) = max(abs((parms%dfx - parms%dfy)*cos(2.*deg2rad(parms%angast)) - GASTIG*cos(2.*deg2rad(GANGAST))), &
            &abs((parms%dfx - parms%dfy)*sin(2.*deg2rad(parms%angast)) - GASTIG*sin(2.*deg2rad(GANGAST))))
        errs(3) = 0.
        errs(5) = 0.
        do i = 1,5
            do j = 1,2
                x = real(GLDIM(1))*(0.1 + 0.2*real(i-1))
                y = real(GLDIM(2))*(0.3 + 0.4*real(j-1))
                call fit%pix2polyvals(x, y, dfx, dfy)
                errs(3) = max(errs(3), abs(0.5*(dfx + dfy) - planted_df(x)))
                errs(5) = max(errs(5), abs((dfx - dfy) - (parms%dfx - parms%dfy)))
            enddo
        enddo
        errs(4) = 0.
        if( l_phase ) errs(4) = abs(parms%phshift - GPHASE)
        on_bound = fit%cont_on_bound - on_bound_bins
        call fit%kill
        call micrograph%kill
    end subroutine planted_errors

    ! What was planted comes back no worse than the fit recovered it on this micrograph when its bins and patches
    ! were refined one at a time (the largest of that fit's errors over three seeds), plus a margin: what two
    ! correct fits may differ by, in microns and in radians. The patches fit no astigmatism: their two defoci
    ! differ by the micrograph's everywhere, up to the rounding of single precision. The patches' fits start at
    ! the micrograph's and none uses all its rounds; a bin's fit that starts away from the answer may, and whether
    ! it does turns on the last bits of the arithmetic, so the bins' are not counted
    subroutine test_planted_fit( l_phase )
        logical, intent(in) :: l_phase
        real, parameter :: MARGIN_DF = 0.001, MARGIN_PHASE = 0.05, ASTIG_ROUNDING = 1.e-5
        real, parameter :: ERR_FIXED(4)  = [1.7839e-3, 5.5202e-3, 3.0068e-2, 0.]
        real, parameter :: ERR_FITTED(4) = [4.8760e-3, 4.8768e-3, 2.8485e-2, 2.9841e-2]
        real    :: errs(5), base(4)
        integer :: on_bound
        write(*,'(A,L1)') 'test_planted_fit, phase fitted: ', l_phase
        base = merge(ERR_FITTED, ERR_FIXED, l_phase)
        call planted_errors(l_phase, errs, on_bound)
        call assert_int(0, on_bound, 'no patch''s continuous fit ends on its bound of rounds')
        call assert_true(errs(1) <= base(1) + MARGIN_DF, 'the planted mean defocus is recovered')
        call assert_true(errs(2) <= base(2) + MARGIN_DF, 'the planted astigmatism is recovered, size and angle')
        call assert_true(errs(3) <= base(3) + MARGIN_DF, 'the patches recover the planted rise of the defocus across the field')
        call assert_true(errs(5) <= ASTIG_ROUNDING, 'the patches have the micrograph''s astigmatism at every place')
        if( l_phase ) call assert_true(errs(4) <= base(4) + MARGIN_PHASE, 'the planted phase shift is recovered')
    end subroutine test_planted_fit

    ! Astigmatism at the tolerance of a wide search, with rings out to a fine limit: the best defocus without
    ! astigmatism is then outside the basin of the answer, and only the lattice of starts reaches it
    subroutine test_strong_astigmatism()
        integer,                 parameter   :: LDIM(3) = [768,640,1], BOX = 256, NDF = 4, NANG = 3
        real,                    parameter   :: ASTIG = 0.19, TOLERANCE = 0.1, FINE = 3., MAXERR = 0.01
        class(ctf_estimate_fit), allocatable :: fit
        type(image)     :: field, micrograph
        type(ctf)       :: tfun
        type(ctfparams) :: truth, parms
        real            :: err(3)
        integer         :: idf, iang, nmissed
        write(*,'(A)') 'test_strong_astigmatism'
        call set_fixed_seed(20261230)
        call field%new(LDIM, SMPD)
        call micrograph%new(LDIM, SMPD)
        call field%gauran(0., 1.)
        call field%fft
        truth%smpd  = SMPD
        truth%kv    = 300.
        truth%cs    = 2.7
        truth%fraca = 0.1
        tfun = ctf(SMPD, truth%kv, truth%cs, truth%fraca)
        allocate(fit)
        nmissed = 0
        do idf = 1,NDF
            do iang = 1,NANG
                truth%dfx    = 0.7 + 0.6*real(idf-1) + 0.5*ASTIG
                truth%dfy    = truth%dfx - ASTIG
                truth%angast = 20. + 55.*real(iang-1)
                call memoize_ft_maps(LDIM, SMPD)
                call micrograph%copy(field)
                call micrograph%apply_ctf(tfun, 'ctf', truth)
                call micrograph%ifft
                parms = truth
                call fit%new(micrograph, BOX, parms, [0.3,5.0], [30.,FINE], TOLERANCE, [0.,PI/2.], PI/18.)
                call fit%fit(parms, 50.)
                call fit%kill
                err = [0.5*(parms%dfx + parms%dfy - truth%dfx - truth%dfy), &
                    &(parms%dfx - parms%dfy)*cos(2.*deg2rad(parms%angast)) - ASTIG*cos(2.*deg2rad(truth%angast)), &
                    &(parms%dfx - parms%dfy)*sin(2.*deg2rad(parms%angast)) - ASTIG*sin(2.*deg2rad(truth%angast))]
                if( maxval(abs(err)) > MAXERR ) nmissed = nmissed + 1
            enddo
        enddo
        call assert_int(0, nmissed, 'strong astigmatism is recovered at every defocus and angle')
        call field%kill
        call micrograph%kill
    end subroutine test_strong_astigmatism

    ! The sampling is below 1.4 A, so the resolution estimate resamples its spectrum, and the micrograph has
    ! three tiles a patch and axis, so the patches are fitted too.
    subroutine test_fit_any_team()
        integer,                 parameter   :: LDIM(3) = [768,640,1], BOX = 256, NVALS = 10
        class(ctf_estimate_fit), allocatable :: fit
        type(image)     :: micrograph, work
        type(ctf)       :: tfun
        type(ctfparams) :: truth, parms
        real            :: found(NVALS), serial(NVALS)
        integer         :: team, nthr_saved
        write(*,'(A)') 'test_fit_any_team'
        truth%smpd    = SMPD
        truth%kv      = 300.
        truth%cs      = 2.7
        truth%fraca   = 0.1
        truth%dfx     = DFX
        truth%dfy     = DFY
        truth%angast  = ANGAST
        truth%phshift = 0.
        call set_fixed_seed(20261231)
        call micrograph%new(LDIM, SMPD)
        call micrograph%gauran(0., 1.)
        call micrograph%fft
        call memoize_ft_maps(LDIM, SMPD)
        tfun = ctf(SMPD, truth%kv, truth%cs, truth%fraca)
        call micrograph%apply_ctf(tfun, 'ctf', truth)
        call micrograph%ifft
        allocate(fit)
        serial = 0.
        nthr_saved = omp_get_max_threads()
        do team = 1,5,2
            !$ call omp_set_num_threads(team)
            call work%copy(micrograph)
            parms = truth
            parms%dfx    = 0.
            parms%dfy    = 0.
            parms%angast = 0.
            parms%l_fit_phshift = .false.
            ! the team of three transforms its thirty tiles five at a time
            fit%batch_bytes = merge(TILE_BATCH_BYTES, 40_int64*BOX*BOX, team /= 3)
            call fit%new(work, BOX, parms, [0.3,5.0], [30.,5.], 0.05, [0.,PI/2.], PI/18.)
            call assert_int(merge(30, 5, team /= 3), fit%ntiles_batch, 'the byte bound sets the tiles of a batch')
            call fit%fit(parms, 50.)
            call fit%fit_patches
            found(1:6) = [parms%dfx, parms%dfy, parms%angast, fit%get_ccfit(), fit%get_ctfres(), fit%get_icefrac()]
            call fit%pix2polyvals(100., 80.,  found(7), found(8))
            call fit%pix2polyvals(650., 560., found(9), found(10))
            call fit%kill
            if( team == 1 )then
                serial = found
                call assert_true(abs(0.5*(found(1)+found(2)) - 0.5*(DFX+DFY)) < 0.05, 'the fit finds the planted defocus')
            endif
            call assert_true(all(found == serial), 'the fit, its patches and its resolution are the serial bits for a forced team and any batch of tiles')
        enddo
        !$ call omp_set_num_threads(nthr_saved)
        call work%kill
        call micrograph%kill
    end subroutine test_fit_any_team

    ! The plant adds the rows as an OpenMP reduction would: a float32 partial sum for every thread's rows, the
    ! partial sums added in thread order.
    subroutine test_shell_average_any_team()
        integer,                 parameter   :: BOX = 256
        class(ctf_estimate_fit), allocatable :: fit
        real,                    allocatable :: ctf1d(:), nextrema1d(:), serial(:), found(:), grouped(:,:), part(:), row(:)
        integer,                 allocatable :: nvals(:), counts(:)
        type(ctf) :: tfun
        real      :: spec(BOX,BOX), spafreq, mid_angast
        integer   :: nshells, sh, team, ithr, j, lo, hi, nthr_saved
        write(*,'(A)') 'test_shell_average_any_team'
        nshells = floor(sqrt(2.)*real(BOX/2))
        allocate(ctf1d(0:nshells), nextrema1d(0:nshells), serial(0:nshells), found(0:nshells), part(0:nshells),&
            &row(0:nshells), grouped(0:nshells,2:3), nvals(0:nshells), counts(0:nshells), fit)
        fit%box = BOX
        call memoize_ft_maps([BOX,BOX,1], SMPD)
        tfun = ctf(SMPD, 300., 2.7, 0.1)
        call tfun%init(DFX, DFY, ANGAST)
        mid_angast = deg2rad(ANGAST + 45.)
        do sh = 0,nshells
            spafreq        = real(sh) / real(BOX)
            ctf1d(sh)      = -tfun%eval_canonical(spafreq*spafreq, mid_angast, 0.)
            nextrema1d(sh) = real(tfun%nextrema(spafreq*spafreq, mid_angast, 0.))
        enddo
        call set_fixed_seed(20261231)
        call random_number(spec)
        nthr_saved = omp_get_max_threads()
        grouped = 0.
        do team = 1,5
            !$ call omp_set_num_threads(team)
            call fit%shell_average(tfun, 0., 1., ctf1d, nextrema1d, spec, found, nvals)
            if( team == 1 ) serial = found
            call assert_true(all(found == serial), 'the shell average is the serial bits for a forced team')
            if( team == 2 .or. team == 3 )then
                do ithr = 1,team
                    lo   = (ithr - 1) * (BOX / team) + min(ithr - 1, mod(BOX, team)) + 1
                    hi   = ithr * (BOX / team) + min(ithr, mod(BOX, team))
                    part = 0.
                    do j = lo,hi
                        call fit%shell_row(tfun, 0., 1., ctf1d, nextrema1d, spec, j, row, counts)
                        part = part + row
                    enddo
                    grouped(:,team) = grouped(:,team) + part
                enddo
                where( nvals > 0 ) grouped(:,team) = grouped(:,team) / real(nvals)
            endif
        enddo
        !$ call omp_set_num_threads(nthr_saved)
        call assert_true(sum(nvals) == BOX*BOX .and. count(nvals > 100) > nshells/2, 'every pixel is in a shell, and most shells are filled')
        call assert_true(any(grouped(:,2) /= grouped(:,3)), 'plant: the shell average grouped by the team changes with it')
        call assert_true(all(abs(grouped(:,2) - serial) <= 1.e-4), 'and it is the same average to rounding')
    end subroutine test_shell_average_any_team

end submodule simple_ctf_estimate_fit_tester
