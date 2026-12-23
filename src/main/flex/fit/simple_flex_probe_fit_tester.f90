!@descr: white-box tests of the flex probe-part codec and symmetry-aware polar bank setup
submodule (simple_flex_probe_fit) simple_flex_probe_fit_tester
use simple_test_utils,      only: assert_true
use simple_syslib,          only: del_file
use simple_rnd,             only: seed_rnd_fixed
use simple_flex_pca_rounds, only: flex_pca_rounds_shmem
implicit none

contains

    module subroutine run_all_flex_probe_fit_tests()
        write(*,'(A)') '**** running all flex probe-fit tests ****'
        call test_probe_part_codec()
        call test_paired_prior()
        call test_polar_bank_symmetry('c1')
        call test_polar_bank_symmetry('d2')
        call test_polar_bank_symmetry('c4')
    end subroutine run_all_flex_probe_fit_tests

    ! The two halves have different, exactly soluble two-cluster priors. A reused worker
    ! receives the next round's precision products even when its local shard is tiny.
    subroutine test_paired_prior()
        use simple_flex_pca_stages, only: PCA_STAGE_PROBE
        character(len=*),     parameter   :: PRIOR_FILE = 'test_flex_probe_prior.bin'
        type(flex_probe_fit), allocatable :: master(:), worker(:)
        integer  :: f
        real(dp) :: scale
        allocate(master(2), worker(2))
        do f = 1, 2
            associate( m => master(f), w => worker(f) )
                m%spec%id = f
                m%model%ncomp = 1
                m%spec%kmix = 2
                m%spec%l_mix_req = .true.
                m%spec%n_mix_warm = 1
                m%spec%npp = 5
                m%iter%nval = 4
                allocate(m%iter%gam_sum(1), source=40.d0*f*f)
                allocate(m%model%z(5,1))
                m%model%z(:,1) = f*[-4.d0,-2.d0,0.d0,2.d0,4.d0]
                w%spec%id = f
                w%model%ncomp = 1
                w%spec%kmix = 2
                w%spec%npp = 2
            end associate
        end do
        call exchange_prior(PRIOR_FILE, master, PCA_STAGE_PROBE, 1, reading=.false.)
        call exchange_prior(PRIOR_FILE, worker, PCA_STAGE_PROBE, 1, reading=.true.)
        do f = 1, 2
            call assert_true(.not. worker(f)%history%l_mix_active, 'plain first round on both shards')
            call update_mixture(master(f), 1)
            call assert_true(master(f)%history%l_mix_active .and. .not. master(f)%history%l_mix_used, &
                &'initialisation changes the next prior only')
            master(f)%history%l_mix_used = master(f)%history%l_mix_active
        end do
        call exchange_prior(PRIOR_FILE, master, PCA_STAGE_PROBE, 2, reading=.false.)
        call exchange_prior(PRIOR_FILE, worker, PCA_STAGE_PROBE, 2, reading=.true.)
        do f = 1, 2
            scale = real(f,dp)
            associate( h => worker(f)%history )
                call assert_true(h%l_mix_active .and. worker(f)%spec%npp_global == 5, 'active prior and whole fit size')
                call assert_true(h%mix_Ominv(1,1) == 1.d0/scale**2 .and. all(abs(h%mix_Omxi) == 3.d0/scale), &
                    &'half-specific precision and means from all nonzero rows')
                call assert_true(all(h%mix_xiOx == 9.d0) .and. all(abs(h%mix_lpi + log(2.d0)) < 1.d-12), &
                    &'equal weights and component offsets')
            end associate
            ! Responsibilities 1:3, means 2 and 4, unit conditional variance.
            associate( h => master(f)%history )
                allocate(h%dm_sr(2), source=[1.d0,3.d0])
                allocate(h%dm_sm(1,2), h%dm_smm(1,1,2), h%dm_sai(1,1))
                h%dm_sm(1,:) = [2.d0,12.d0]
                h%dm_smm(1,1,:) = [4.d0,48.d0]
                h%dm_sai = 4.d0
            end associate
            call update_mixture(master(f), 2)
            call assert_true(all(master(f)%history%mix_pi == [0.25d0,0.75d0]) .and. &
                &all(master(f)%history%mix_Omxi(1,:) == [2.d0,4.d0]), 'active round uses reduced moments')
        end do
        call exchange_prior(PRIOR_FILE, master, PCA_STAGE_PROBE, 3, reading=.false.)
        call exchange_prior(PRIOR_FILE, worker, PCA_STAGE_PROBE, 3, reading=.true.)
        call del_file(PRIOR_FILE)
        do f = 1, 2
            call assert_true(all(worker(f)%history%mix_Omxi(1,:) == [2.d0,4.d0]), 'reused worker receives updated prior')
            call master(f)%kill
            call worker(f)%kill
        end do
    end subroutine test_paired_prior

    ! Symmetry mates of exact bank directions retain their known in-plane rotations.
    ! Inputs use explicit C4 rotations and D2 sign flips, independently of the symmetry mapper.
    subroutine test_polar_bank_symmetry( pgrp )
        use simple_core_module_api,    only: logfhandle, oris, OSMPL_PAD_FAC
        use simple_ori_utils,          only: euler2m, m2euler
        use simple_linalg,             only: deg2rad
        use simple_flex_pca_fit_types, only: cleanup_plane
        !$ use omp_lib,                only: omp_get_max_threads
        character(len=*), intent(in) :: pgrp
        integer, parameter :: BOX = 12, NPOSE = 3
        real,    parameter :: ANGLES(3,NPOSE) = reshape([30.,40.,27., 75.,65.,123., 60.,25.,271.], [3,NPOSE])
        real,    parameter :: DSIGNS(3,4)     = reshape([1.,1.,1., -1.,-1.,1., 1.,-1.,-1., -1.,1.,-1.], [3,4])
        ! Matrix/Euler round trips and single-precision trigonometry, away from the poles.
        real,                  parameter           :: FRAME_TOL = 128.*epsilon(1.0)
        class(builder),        allocatable         :: build
        class(flex_probe_fit), allocatable         :: fit
        class(oris),           allocatable, target :: field
        type(oris)        :: dirs
        type(ori)         :: o
        type(fplane_type) :: fpl
        real, allocatable :: saved_euls(:,:)
        real               :: euls(3), rot(3,3), mate(3,3), symmat(3,3), frame(3,3), cs(2), expected(2), a
        real               :: raw_snap_error, raw_frame_error
        integer            :: nsym, np, nthr, i, j, g, row, idir(NPOSE), saved_log, scratch_log
        character(len=100) :: tag
        write(*,'(2A)') 'test_polar_bank_symmetry ', pgrp
        allocate(build, fit, field)
        call build%pgrpsyms%new(pgrp)
        nsym = build%pgrpsyms%get_nsym()
        np = NPOSE*nsym
        call field%new(np, is_ptcl=.true.)
        build%spproj_field => field
        ! 50,000 global particles imply 1,250 directions even on a small shard.
        fit%spec%npp_global = 50000
        call dirs%new(1250, is_ptcl=.false.)
        call build%pgrpsyms%build_refspiral(dirs)
        allocate(saved_euls(3,np))
        raw_snap_error = 0.
        raw_frame_error = 0.
        do i = 1, NPOSE
            call o%new(is_ptcl=.true.)
            call o%set_euler(ANGLES(:,i))
            idir(i) = dirs%find_closest_proj(o)
            euls = dirs%get_euler(idir(i))
            euls(3) = ANGLES(3,i)
            rot = euler2m(euls)
            expected = [cos(deg2rad(euls(3))), sin(deg2rad(euls(3)))]
            do g = 1, nsym
                symmat = 0.
                if( pgrp == 'd2' )then
                    do j = 1, 3
                        symmat(j,j) = DSIGNS(j,g)
                    end do
                else
                    a = deg2rad(real(g-1)*90.)
                    symmat(1,:) = [cos(a), sin(a), 0.]
                    symmat(2,:) = [-sin(a), cos(a), 0.]
                    symmat(3,3) = 1.
                endif
                mate = matmul(rot, symmat)
                call o%set_euler(m2euler(mate))
                call o%set_shift([1.25,-2.5])
                row = (i-1)*nsym + g
                call field%set_ori(row, o)
                saved_euls(:,row) = o%get_euler()
                ! Controls for missing mapping, and for mapping the normal but retaining the raw frame.
                frame = matmul(mate, transpose(dirs%get_mat(idir(i))))
                raw_snap_error = max(raw_snap_error, 1.-frame(3,3))
                cs = frame(1,1:2)/sqrt(sum(frame(1,1:2)**2))
                raw_frame_error = max(raw_frame_error, maxval(abs(cs-expected)))
            end do
        end do
        allocate(fit%estep, fit%model%basis_vols(1))
        fit%model%ncomp = 1
        fit%spec%npp = np
        allocate(fit%spec%ppinds(np), source=[(i,i=1,np)])
        call fit%model%mean_vol%new(BOX, 1.)
        call fit%model%mean_vol%prepare
        call fit%model%basis_vols(1)%new(BOX, 1.)
        call fit%model%basis_vols(1)%prepare
        allocate(fpl%cmplx_plane(-BOX/2:BOX/2,-BOX/2:0), source=cmplx(0.,0.))
        fpl%nyq = OSMPL_PAD_FAC*(BOX/2)
        nthr = 1
        !$ nthr = omp_get_max_threads()
        allocate(fit%diag%sec_bank_thr(nthr), source=0._dp)
        saved_log = logfhandle
        open(newunit=scratch_log, status='scratch', action='readwrite')
        logfhandle = scratch_log
        call fit_polar_bank_build(build, fit, fit%model%mean_vol, fpl, nthr)
        logfhandle = saved_log
        close(scratch_log)
        do i = 1, NPOSE
            expected = [cos(deg2rad(ANGLES(3,i))), sin(deg2rad(ANGLES(3,i)))]
            do g = 1, nsym
                row = (i-1)*nsym + g
                write(tag,'(A,A,I0,A,I0)') pgrp, ' pose ', i, ' mate ', g
                call assert_true(fit%estep%dir_es(row) == idir(i), trim(tag)//': the symmetry mate selects its exact bank direction')
                cs = [fit%estep%cae(row), fit%estep%sae(row)]
                call assert_true(maxval(abs(cs-expected)) <= FRAME_TOL, &
                    &trim(tag)//': the mapped frame retains the known nonzero in-plane angle')
                call assert_true(all(field%get_euler(row) == saved_euls(:,row)), &
                    &trim(tag)//': bank setup preserves the stored particle pose')
                call field%get_ori(row, o)
                call assert_true(all(o%get_2Dshift() == [1.25,-2.5]), trim(tag)//': bank setup preserves the particle shift')
            end do
        end do
        if( nsym > 1 )then
            call assert_true(raw_snap_error > 0.1, pgrp//': unmapped symmetry mates miss the correct bank normal')
            call assert_true(raw_frame_error > 0.1, pgrp//': mapping only the normal leaves an incorrect in-plane frame')
        endif
        call cleanup_plane(fpl)
        call fit%kill
        call o%kill
        call dirs%kill
        nullify(build%spproj_field)
        call field%kill
        call build%pgrpsyms%kill
        deallocate(build, fit, field, saved_euls)
    end subroutine test_polar_bank_symmetry

    ! every payload block of one fit survives the writer and the reduce bit for bit
    subroutine test_probe_part_codec()
        class(parameters), allocatable :: params
        logical                     :: pass
        type(flex_probe_part)       :: src, dst
        type(flex_pca_rounds_shmem) :: rounds
        type(string)                :: fname, tmp_fname
        integer                     :: q, p, funit
        real                        :: xr, xi
        src%ncomp  = 2
        src%nval   = 4
        src%nll_sum = 1.25d0
        allocate(src%gam_sum(2))
        allocate(src%mix_sr(2), src%mix_sm(2,2), src%mix_smm(2,2,2), src%mix_sainv(2,2))
        allocate(src%z_warm(5,2))
        allocate(src%pinds(5), source=[1,2,5,6,9])
        allocate(dst%pinds(5), source=src%pinds)
        allocate(src%kpk_e(3,4), src%kpk_o(3,4), src%rpk_e(2,4), src%rpk_o(2,4))
        dst%ncomp = src%ncomp
        allocate(dst%gam_sum(2), source=0.d0)
        allocate(dst%mix_sr(2), dst%mix_sm(2,2), dst%mix_smm(2,2,2), dst%mix_sainv(2,2), source=0.d0)
        allocate(dst%z_warm(5,2), source=0.d0)
        allocate(dst%kpk_e(3,4), dst%kpk_o(3,4), source=0.)
        allocate(dst%rpk_e(2,4), dst%rpk_o(2,4), source=cmplx(0.,0.))
        call seed_rnd_fixed(20261008)
        call random_number(src%gam_sum); call random_number(src%mix_sr)
        call random_number(src%mix_sm); call random_number(src%mix_smm)
        call random_number(src%mix_sainv); call random_number(src%z_warm)
        call random_number(src%kpk_e); call random_number(src%kpk_o)
        do p = 1, 4
            do q = 1, 2
                call random_number(xr); call random_number(xi)
                src%rpk_e(q,p) = cmplx(xr,xi)
                call random_number(xr); call random_number(xi)
                src%rpk_o(q,p) = cmplx(xr,xi)
            end do
        end do
        allocate(params)
        params%numlen = 4
        fname = rounds%part_fname('probe', 1, params%numlen)
        call open_probe_part_write(fname, 1, funit, tmp_fname)
        call write_probe_part_fit(funit, src)
        call close_probe_part_write(funit, tmp_fname, fname)
        call reduce_probe_parts(params, rounds, dst)
        ! The reducer owns normal cleanup; keep the fixture idempotent if that lifecycle
        ! changes or an implementation returns after a successful read without deleting.
        call del_file(fname)
        pass = src%ncomp == dst%ncomp .and. src%nval == dst%nval .and. src%nll_sum == dst%nll_sum
        pass = pass .and. size(src%pinds) == dst%nrows
        pass = pass .and. all(src%gam_sum == dst%gam_sum)
        pass = pass .and. all(src%mix_sr == dst%mix_sr) .and. all(src%mix_sm == dst%mix_sm)
        pass = pass .and. all(src%mix_smm == dst%mix_smm) .and. all(src%mix_sainv == dst%mix_sainv)
        pass = pass .and. all(src%z_warm == dst%z_warm)
        pass = pass .and. all(src%kpk_e == dst%kpk_e) .and. all(src%kpk_o == dst%kpk_o)
        pass = pass .and. all(src%rpk_e == dst%rpk_e) .and. all(src%rpk_o == dst%rpk_o)
        call fname%kill
        call src%kill
        call dst%kill
        deallocate(params)
        call assert_true(pass, 'probe-part codec round trip is bit exact for every payload block')
    end subroutine test_probe_part_codec

end submodule simple_flex_probe_fit_tester
