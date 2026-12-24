!@descr: flex_pca: the fit engine: one master loop for single, paired and worker fits, the distributed round, the probe part codec and its reduces
submodule (simple_flex_probe_fit) simple_flex_probe_fit_engine
!$ use omp_lib,                    only: omp_get_max_threads
use simple_core_module_api,        only: del_file, dtiny, fclose, file_exists, fileiochk, fopen, logfhandle, &
    &simple_rename, tic, timer_int_kind, toc
use, intrinsic :: iso_fortran_env, only: int64
use simple_flex_pca_plane_cache,   only: plane_cache_bytes
use simple_defs,                   only: L_BENCH_GLOB
use simple_flex_pca_stages,        only: flex_stage_request, PCA_STAGE_PROBE, PCA_STAGE_FULLSET
use simple_flex_pca_artifacts,     only: FLEX_PCA_PART_MAGIC
use simple_flex_pca_basis,         only: save_probe_state, COV_PROBE_META
use simple_flex_pca_util,          only: cov_stage_subsample
use simple_flex_pca_fit_types,     only: probe_part_borrow, probe_part_restore
implicit none
#include "simple_local_flags.inc"

contains

    ! Master-side reduce: fold every worker's paired part into both fits' accumulators,
    ! streaming -- one part resident at a time, per-fit blocks in fit order, file deleted after.
    module subroutine paired_reduce_parts( params, fits, rounds )
        class(flex_pca_rounds), intent(inout) :: rounds
        class(parameters),      intent(in)    :: params
        type(flex_probe_fit),   intent(inout) :: fits(2)
        type(flex_probe_part)   :: acc(2)
        type(string)            :: fname
        integer                 :: ipart, funit, f
        integer(timer_int_kind) :: t_red
        t_red = tic()
        do f = 1, 2
            call probe_part_borrow(acc(f), fits(f))
        end do
        do ipart = 1, rounds%nparts()
            fname = rounds%part_fname('probe', ipart, params%numlen)
            call open_probe_part_read(fname, 2, funit)
            do f = 1, 2
                call fold_probe_part_fit(funit, acc(f))
            end do
            call close_probe_part_read(funit, fname)
            call fname%kill
        end do
        do f = 1, 2
            if( acc(f)%nrows /= fits(f)%spec%npp ) THROW_HARD('incomplete paired probe selection')
            call probe_part_restore(acc(f), fits(f))
            call acc(f)%kill
        end do
        write(logfhandle,'(A,I0,A,I0,A,I0,A,F8.1)') '>>> FLEX_PCA reduced paired parts=', &
            &rounds%nparts(), '  valid A=', fits(1)%iter%nval, '  valid B=', fits(2)%iter%nval, &
            &'  seconds=', toc(t_red)
        call flush(logfhandle)
    end subroutine paired_reduce_parts

    ! Fold single-fit parts through the shared streaming codec.
    module subroutine reduce_probe_parts( params, rounds, part )
        class(parameters),      intent(in)    :: params
        class(flex_pca_rounds), intent(inout) :: rounds
        type(flex_probe_part),  intent(inout) :: part
        type(string)            :: fname
        integer                 :: ipart, funit
        integer(timer_int_kind) :: t_red
        t_red = tic()
        do ipart = 1, rounds%nparts()
            fname = rounds%part_fname('probe', ipart, params%numlen)
            call open_probe_part_read(fname, 1, funit)
            call fold_probe_part_fit(funit, part)
            call close_probe_part_read(funit, fname)
            call fname%kill
        end do
        if( part%nrows /= size(part%pinds) ) THROW_HARD('incomplete probe selection')
        write(logfhandle,'(A,I0,A,I0,A,F8.1)') '>>> FLEX_PCA reduced probe parts=',rounds%nparts(), &
            &'  valid particles=',part%nval,'  seconds=',toc(t_red)
        call flush(logfhandle)
    end subroutine reduce_probe_parts

    ! Open one part for writing and emit the file header. The caller then writes one
    ! block per fit with write_probe_part_fit, in fit order, and closes with
    ! close_probe_part_write (which renames the .tmp so the master only ever sees
    ! complete files).
    module subroutine open_probe_part_write( fname, nfits, funit, tmp_fname )
        class(string), intent(in)  :: fname
        integer,       intent(in)  :: nfits
        integer,       intent(out) :: funit
        type(string),  intent(out) :: tmp_fname
        integer :: io_stat
        tmp_fname = fname//'.tmp'
        call fopen(funit, file=tmp_fname, access='STREAM', action='WRITE', status='REPLACE', iostat=io_stat)
        call fileiochk('open_probe_part_write; open', io_stat)
        write(funit, iostat=io_stat) FLEX_PCA_PART_MAGIC, PROBE_PART_VERSION, nfits
        call fileiochk('open_probe_part_write; header', io_stat)
    end subroutine open_probe_part_write

    ! One fit's block: sub-header (rank, pair count, valid count, mixture size), Gamma and likelihood
    ! sums, the mixture statistics, the packed pair kernels and right-hand sides.
    module subroutine write_probe_part_fit( funit, part )
        integer,               intent(in) :: funit
        type(flex_probe_part), intent(in) :: part
        integer :: io_stat, subhdr(4), kmix_w
        kmix_w = 0
        if( allocated(part%mix_sr) ) kmix_w = size(part%mix_sr)
        subhdr = [part%ncomp, size(part%kpk_e,1), part%nval, kmix_w]
        write(funit, iostat=io_stat) subhdr, part%iteration, part%fit_id, size(part%pinds), part%pinds
        call fileiochk('write_probe_part_fit; sub-header', io_stat)
        write(funit, iostat=io_stat) part%gam_sum, part%nll_sum
        call fileiochk('write_probe_part_fit; gamma and loglik', io_stat)
        if( kmix_w > 0 )then
            write(funit, iostat=io_stat) part%mix_sr, part%mix_sm, part%mix_smm, part%mix_sainv
            call fileiochk('write_probe_part_fit; mixture payload', io_stat)
            if( allocated(part%z_warm) )then
                if( size(part%z_warm,1) /= size(part%pinds) ) THROW_HARD('probe latent row mismatch')
                write(funit, iostat=io_stat) size(part%pinds), part%z_warm
            else
                write(funit, iostat=io_stat) 0
            endif
            call fileiochk('write_probe_part_fit; warm-up rows', io_stat)
        endif
        call write_probe_part_kernels(funit, part%kpk_e, part%kpk_o, part%rpk_e, part%rpk_o, 'write_probe_part_fit')
    end subroutine write_probe_part_fit

    ! trailing PCG kernel block of one fit: the pair count (0 when the fit does not solve by PCG), then
    ! the packed even and odd kernel sums
    ! PCG kernel and rhs payload of a part: the packed arrays on the band list, slot for slot. Every
    ! process derives the same list from (box, band, rank), so the reader adds by slot; the list
    ! length travels in the shape and is checked.
    subroutine write_probe_part_kernels( funit, kpk_e, kpk_o, rpk_e, rpk_o, who )
        integer,              intent(in) :: funit
        real,    allocatable, intent(in) :: kpk_e(:,:), kpk_o(:,:)
        complex, allocatable, intent(in) :: rpk_e(:,:), rpk_o(:,:)
        character(len=*),     intent(in) :: who
        integer :: io_stat, nkp, nrp
        nkp = 0
        if( allocated(kpk_e) .and. allocated(kpk_o) ) nkp = size(kpk_e,1)
        write(funit, iostat=io_stat) nkp
        call fileiochk(who//'; PCG kernel count', io_stat)
        if( nkp > 0 )then
            write(funit, iostat=io_stat) shape(kpk_e)
            write(funit, iostat=io_stat) kpk_e, kpk_o
            call fileiochk(who//'; PCG kernel payload', io_stat)
        endif
        nrp = 0
        if( allocated(rpk_e) .and. allocated(rpk_o) ) nrp = size(rpk_e,1)
        write(funit, iostat=io_stat) nrp
        call fileiochk(who//'; PCG rhs count', io_stat)
        if( nrp > 0 )then
            write(funit, iostat=io_stat) shape(rpk_e)
            write(funit, iostat=io_stat) rpk_e, rpk_o
            call fileiochk(who//'; PCG rhs payload', io_stat)
        endif
    end subroutine write_probe_part_kernels

    ! read one fit's trailing PCG kernel block and ADD it into the packed sums (a part written by a
    ! non-PCG fit carries a zero count; a PCG part folded into a non-PCG reduce is a mismatch)
    subroutine fold_probe_part_kernels( funit, kpk_e, kpk_o, rpk_e, rpk_o, who )
        integer,              intent(in)    :: funit
        real,    allocatable, intent(inout) :: kpk_e(:,:), kpk_o(:,:)
        complex, allocatable, intent(inout) :: rpk_e(:,:), rpk_o(:,:)
        character(len=*),     intent(in)    :: who
        real,    allocatable :: gke(:,:), gko(:,:)
        complex, allocatable :: gqe(:,:), gqo(:,:)
        integer :: io_stat, nkp, nrp, kshape(2)
        read(funit, iostat=io_stat) nkp
        call fileiochk(who//'; PCG kernel count', io_stat)
        if( nkp == 0 )then
            if( allocated(kpk_e) ) THROW_HARD(who//': part carries no PCG kernels but the reduce expects them')
        else
            if( .not. (allocated(kpk_e) .and. allocated(kpk_o)) ) &
                &THROW_HARD(who//': part carries PCG kernels the reduce did not expect')
            read(funit, iostat=io_stat) kshape
            call fileiochk(who//'; PCG kernel shape', io_stat)
            if( any(kshape /= shape(kpk_e)) ) THROW_HARD(who//': PCG kernel band-list shape mismatch (part from another lattice or band)')
            allocate(gke(kshape(1),kshape(2)), gko(kshape(1),kshape(2)))
            read(funit, iostat=io_stat) gke, gko
            call fileiochk(who//'; PCG kernel payload', io_stat)
            !$omp parallel workshare default(shared)
            kpk_e = kpk_e + gke
            kpk_o = kpk_o + gko
            !$omp end parallel workshare
            deallocate(gke, gko)
        endif
        read(funit, iostat=io_stat) nrp
        call fileiochk(who//'; PCG rhs count', io_stat)
        if( nrp == 0 )then
            if( allocated(rpk_e) ) THROW_HARD(who//': part carries no PCG right-hand sides but the reduce expects them')
            return
        endif
        if( .not. (allocated(rpk_e) .and. allocated(rpk_o)) ) &
            &THROW_HARD(who//': part carries PCG right-hand sides the reduce did not expect')
        read(funit, iostat=io_stat) kshape
        call fileiochk(who//'; PCG rhs shape', io_stat)
        if( any(kshape /= shape(rpk_e)) ) THROW_HARD(who//': PCG rhs band-list shape mismatch (part from another lattice or band)')
        allocate(gqe(kshape(1),kshape(2)), gqo(kshape(1),kshape(2)))
        read(funit, iostat=io_stat) gqe, gqo
        call fileiochk(who//'; PCG rhs payload', io_stat)
        !$omp parallel workshare default(shared)
        rpk_e = rpk_e + gqe
        rpk_o = rpk_o + gqo
        !$omp end parallel workshare
        deallocate(gqe, gqo)
    end subroutine fold_probe_part_kernels

    module subroutine close_probe_part_write( funit, tmp_fname, fname )
        integer,       intent(in)    :: funit
        type(string),  intent(inout) :: tmp_fname
        class(string), intent(in)    :: fname
        call fclose(funit)
        call simple_rename(tmp_fname, fname)
        call tmp_fname%kill
    end subroutine close_probe_part_write

    ! Open one part for reduction and validate its fit count before streaming the fit blocks.
    module subroutine open_probe_part_read( fname, nfits, funit )
        class(string), intent(in)  :: fname
        integer,       intent(in)  :: nfits
        integer,       intent(out) :: funit
        integer :: io_stat, magic, ver, nfits_in
        if( .not. file_exists(fname) ) THROW_HARD('missing probe part: '//fname%to_char())
        call fopen(funit, file=fname, access='STREAM', action='READ', status='OLD', iostat=io_stat)
        call fileiochk('open_probe_part_read; open '//fname%to_char(), io_stat)
        read(funit, iostat=io_stat) magic, ver, nfits_in
        call fileiochk('open_probe_part_read; header', io_stat)
        if( magic /= FLEX_PCA_PART_MAGIC ) THROW_HARD('bad probe part magic')
        if( ver /= PROBE_PART_VERSION ) THROW_HARD('bad probe part version')
        if( nfits_in /= nfits ) THROW_HARD('probe part nfits mismatch')
    end subroutine open_probe_part_read

    ! Fold one fit's block from an open part into that fit's accumulators (borrowed inside
    ! `part`); ncomp is checked against that fit's own expectation.
    module subroutine fold_probe_part_fit( funit, part )
        integer,               intent(in)    :: funit
        type(flex_probe_part), intent(inout) :: part
        real(dp), allocatable :: gbuf(:)
        integer,  allocatable :: rows(:)
        real(dp), allocatable :: msr(:), msm(:,:), msmm(:,:,:), msai(:,:)
        real(dp) :: nllbuf
        integer  :: io_stat, subhdr(4), iteration, fit_id, nrows, nz_part, first, last
        read(funit, iostat=io_stat) subhdr, iteration, fit_id, nrows
        call fileiochk('fold_probe_part_fit; sub-header', io_stat)
        if( subhdr(1) /= part%ncomp ) THROW_HARD('probe part per-fit ncomp mismatch')
        if( subhdr(2) /= size(part%kpk_e,1) ) THROW_HARD('probe part per-fit npairs mismatch')
        if( iteration /= part%iteration .or. fit_id /= part%fit_id ) THROW_HARD('wrong probe iteration or fit')
        if( nrows < 1 .or. nrows > size(part%pinds)-part%nrows ) THROW_HARD('invalid probe part length')
        if( subhdr(3) < 0 .or. subhdr(3) > nrows ) THROW_HARD('invalid probe valid count')
        first = part%nrows+1
        last = part%nrows+nrows
        allocate(rows(nrows))
        read(funit, iostat=io_stat) rows
        call fileiochk('fold_probe_part_fit; selected particles', io_stat)
        if( any(rows /= part%pinds(first:last)) ) THROW_HARD('probe part out of selection order')
        part%nrows = last
        allocate(gbuf(size(part%gam_sum)))
        read(funit, iostat=io_stat) gbuf, nllbuf
        call fileiochk('fold_probe_part_fit; gamma and loglik', io_stat)
        part%gam_sum = part%gam_sum + gbuf
        part%nll_sum = part%nll_sum + nllbuf
        part%nval    = part%nval + subhdr(3)
        if( allocated(part%mix_sr) )then
            if( subhdr(4) /= size(part%mix_sr) ) THROW_HARD('probe part per-fit kmix mismatch')
            if( size(part%mix_sm,1) /= part%ncomp .or. size(part%mix_smm,1) /= part%ncomp .or. size(part%mix_sainv,1) /= part%ncomp ) &
                &THROW_HARD('probe part mixture accumulators have stale rank')
            allocate(msr(size(part%mix_sr)), msm(size(part%mix_sm,1),size(part%mix_sm,2)), &
                &msmm(size(part%mix_smm,1),size(part%mix_smm,2),size(part%mix_smm,3)), &
                &msai(size(part%mix_sainv,1),size(part%mix_sainv,2)))
            read(funit, iostat=io_stat) msr, msm, msmm, msai
            call fileiochk('fold_probe_part_fit; mixture', io_stat)
            part%mix_sr    = part%mix_sr    + msr
            part%mix_sm    = part%mix_sm    + msm
            part%mix_smm   = part%mix_smm   + msmm
            part%mix_sainv = part%mix_sainv + msai
            deallocate(msr, msm, msmm, msai)
            read(funit, iostat=io_stat) nz_part
            call fileiochk('fold_probe_part_fit; warm-up count', io_stat)
            if( nz_part /= merge(nrows,0,allocated(part%z_warm)) ) THROW_HARD('wrong probe warm-up count')
            if( nz_part > 0 )then
                read(funit, iostat=io_stat) part%z_warm(first:last,:)
                call fileiochk('fold_probe_part_fit; warm-up rows', io_stat)
            endif
        else
            if( subhdr(4) /= 0 ) THROW_HARD('probe part carries an unexpected mixture block')
        endif
        call fold_probe_part_kernels(funit, part%kpk_e, part%kpk_o, part%rpk_e, part%rpk_o, 'fold_probe_part_fit')
        deallocate(gbuf)
    end subroutine fold_probe_part_fit

    module subroutine close_probe_part_read( funit, fname )
        integer,       intent(in) :: funit
        class(string), intent(in) :: fname
        call fclose(funit)
        call del_file(fname)
    end subroutine close_probe_part_read

    ! Probe-based subspace iteration: alternate a Wiener E-step (per-particle latents in the current
    ! basis) with a weighted-backprojection M-step (Y_q += sum_i z_iq * backproject(r_i)), then
    ! orthonormalize the refined probe volumes into the next basis. The single-fit entry: the
    ! caller's mean and basis handles are hoisted into one fit, iterated by the shared engine
    ! (fit_engine_iterate), and handed back.
    module subroutine probe_subspace_iteration( params, build, plane_store, rec_env, model, sel, niters, rounds, &
        &it_glob, niters_glob, fprefix, meta_fname, pass )
        class(flex_gpu_pass), optional, target, intent(inout)         :: pass
        type(flex_fit_model),                   intent(inout), target :: model ! mean in; basis, prior variances, rank refined in place
        type(flex_selection),                   intent(in)            :: sel
        class(flex_pca_rounds),                 intent(inout)         :: rounds
        class(parameters),                      intent(inout)         :: params
        type(builder),                          intent(inout)         :: build
        class(flex_plane_store),                intent(inout)         :: plane_store
        class(flex_support_environment),        intent(in)            :: rec_env
        integer,                                intent(in)            :: niters
        ! master's global-iteration stamp, passed by a distributed probe worker whose own loop
        ! runs once per relaunch; absent (or 0) in shared-memory runs and on the master itself
        integer, optional, intent(in) :: it_glob, niters_glob
        ! file namespace override (merge full-set pass: never clobber fit A's delivery)
        character(len=*), optional, intent(in) :: fprefix, meta_fname
        type(flex_probe_fit), target      :: fits(1)
        character(len=:),     allocatable :: pfx_l, meta_l
        type(flex_mean_ref) :: means(1)
        integer             :: it_glob_l, niters_glob_l
        pfx_l  = 'flex_pca_pc'
        meta_l = COV_PROBE_META
        if( present(fprefix) )    pfx_l  = trim(fprefix)
        if( present(meta_fname) ) meta_l = trim(meta_fname)
        call fits(1)%new(0, pfx_l, meta_l, sel)
        if( present(pass) ) call fits(1)%borrow(pass, 1)
        allocate(fits(1)%mstep%env)
        call fits(1)%mstep%env%copy_from(rec_env)
        call move_alloc(model%basis_vols, fits(1)%model%basis_vols)
        call move_alloc(model%eigvals,    fits(1)%model%eigvals)
        fits(1)%model%ncomp    = model%ncomp
        fits(1)%model%sig2_eff = model%sig2_eff
        fits(1)%model%sig2     = max(model%sig2_eff, DTINY)
        means(1)%p => model%mean_vol
        ! The probe pass uses every selected particle.
        call cov_stage_subsample(build%spproj_field, fits(1)%spec%sel%pinds, fits(1)%spec%sel%nptcls, 1, 0, 'PROBE', &
            &fits(1)%spec%ppinds, fits(1)%spec%npp)
        allocate(fits(1)%model%z(fits(1)%spec%npp,fits(1)%model%ncomp))
        it_glob_l = 0; niters_glob_l = 0
        if( present(it_glob) )     it_glob_l     = it_glob
        if( present(niters_glob) ) niters_glob_l = niters_glob
        call fit_engine_iterate(params, build, plane_store, fits, means, 1, niters, it_glob_l, niters_glob_l, .false., rounds)
        ! hoisted model handles back to the caller's arguments; everything else the fit holds is freed
        call move_alloc(fits(1)%model%basis_vols, model%basis_vols)
        call move_alloc(fits(1)%model%eigvals,    model%eigvals)
        model%ncomp = fits(1)%model%ncomp
        call fits(1)%kill
    end subroutine probe_subspace_iteration

    ! THE FIT ENGINE: one master loop advancing nfits resident fits -- 1 for the single-fit probe
    ! and the joint full-set pass, 2 for the paired engine over the mod-4 halves (one
    ! it_eff advances BOTH fits). Per iteration every fit begins its iteration, the E-step runs
    ! ONCE over the fits' merged read list (fit_estep_pass; distributed: one qsys round per
    ! iteration, because the basis the E-step projects changes every iteration, then the parts'
    ! reduce; a worker writes its part and returns), then each fit's master tail runs: the
    ! cross-fit-FSC prep, the optional merge stash and the coupled M-step solve. Everything below
    ! the reduce is master-only, so the shared-memory result remains the reference. The loop
    ! exits when every fit has converged.
    !
    ! EFFECTIVE (GLOBAL) ITERATION NUMBERING: a distributed worker is relaunched once per master
    ! EM iteration with niters=1, so its local counter is pinned at 1 in every round. Every
    ! iteration-keyed schedule (mixture warm-up, one-time checks) and every iteration log keys
    ! off it_eff/niters_eff, never it/niters (a schedule keyed off the local counter once left
    ! ~24% of every shard out of the M-step under nparts>1). The master stamps the true iteration
    ! through the stage request; shared memory reduces to it_eff == it.
    module subroutine fit_engine_iterate( params, build, plane_store, fits, means, nfits, niters, &
        &it_glob, niters_glob, l_merge_stash, rounds )
        class(flex_pca_rounds),  intent(inout) :: rounds
        class(parameters),       intent(inout) :: params
        type(builder),           intent(inout) :: build
        class(flex_plane_store), intent(inout) :: plane_store
        integer,                 intent(in)    :: nfits
        type(flex_probe_fit),    intent(inout) :: fits(nfits)
        type(flex_mean_ref),     intent(in)    :: means(nfits)
        integer,                 intent(in)    :: niters
        ! the master's global-iteration stamp on a distributed worker; 0 elsewhere
        integer, intent(in) :: it_glob, niters_glob
        ! paired final stage (merge, don't refit): snapshot each fit's raw M-step
        ! sufficient statistics + entry frame every iteration, pre-ridge pre-solve
        logical, intent(in) :: l_merge_stash
        ! cross-fit-FSC driver context: the paired master writes paired=1 records every
        ! iteration (the single-fit engine writes none); the ridge is their only consumer
        character(len=:), allocatable :: xtag
        type(xfsc_ctx_t)        :: xfctx
        integer                 :: it, it_eff, niters_eff, f, nthr
        logical                 :: l_distr
        type(fit_bench)         :: bench
        integer                 :: ranks(nfits)
        integer(timer_int_kind) :: t_it
        nthr = omp_get_max_threads()
        ! ---- per-fit stage config: the E-step formulation and every per-fit policy value ----
        do f = 1, nfits
            call fits(f)%estep_begin_stage(params, nthr)
        end do
        if( rounds%is_worker() ) call exchange_prior(COV_PROBE_META//'.prior', fits, params%stage, it_glob, reading=.true.)
        ! ---- CROSS-FIT-FSC setup: the ridge defaults OFF; only the paired master is a writer ----
        call xfsc_setup(xfctx, params, fits(1)%spec%kfr_ann, nfits == 2, .not. rounds%is_worker())
        l_distr = rounds%distributed()
        ! ---- DOWNSCALED-PARTICLE CACHE ----
        ! Every EM iteration re-reads and re-preps the SAME particles, and one qsys round is
        ! launched per iteration. Resident lanes release the fit between jobs. The shared
        ! on-disk cache survives and stores the iteration-independent
        ! prefix (noise normalisation, FFT, crop to box_crop), which at box=360/box_crop=64 is where
        ! the measured 48% of probe time goes. Masking keeps the full box.
        if( plane_store%cache_in_use() )then
            write(logfhandle,'(A)') '>>> FLEX_PCA PROBE: particles served from the downscaled cache'
            call flush(logfhandle)
        endif
        if( nfits == 2 )then
            if( l_distr )then
                write(logfhandle,'(A,I0,A)') '>>> FLEX_PCA PAIRED DISTRIBUTED: E-step over ', &
                    &rounds%nparts(), ' parts, one shared-codec part per worker, per-fit reduce'
                call flush(logfhandle)
            endif
            write(logfhandle,'(A,I0,A,I0,A)') '>>> FLEX_PCA PAIRED: basis dim A=',fits(1)%model%ncomp, &
                &' B=',fits(2)%model%ncomp,'  hybrid polar E-step'
            call flush(logfhandle)
        endif
        niters_eff = niters
        if( niters_glob > 0 ) niters_eff = niters_glob
        do it = 1, niters
            it_eff = it
            if( it_glob > 0 ) it_eff = it_glob
            t_it = tic()
            call bench%new
            ranks = fits%model%ncomp
            do f = 1, nfits
                call fits(f)%iter_begin(params, means(f)%p, it_eff, niters_eff, nthr)
                fits(f)%model%z = 0.d0
            end do
            if( l_distr ) rounds%sizes%gpu_master = associated(fits(1)%mstep%solver)
            call bench%lap('iteration setup')
            if( L_BENCH_GLOB .and. .not. rounds%is_worker() ) call size_iteration
            if( l_distr .and. associated(rounds%report) ) call rounds%report(rounds%sizes,'setup')
            ! ---- ACCUMULATE: distributed when the master has parts, in-process otherwise ----
            if( l_distr )then
                call dispatch_round(params, fits, nfits, it_eff, niters_eff, rounds, bench)
                call bench%lap('reduce worker parts')
                if( associated(rounds%report) ) call rounds%report(rounds%sizes,'fold')
            else
                call fit_estep_pass(params, build, plane_store, fits, means, nfits, it_eff, nthr, bench)
                if( associated(rounds%report) ) call size_iteration
                ! fold the thread accumulators (the distributed reduce above sums every worker's
                ! contribution into the fit accumulators instead)
                do f = 1, nfits
                    call fits(f)%iter_reduce(it_eff, nthr)
                end do
                call bench%lap('local reduction')
                if( rounds%is_worker() )then
                    ! Reject an incomplete route before publishing any part, even without BENCH.
                    if( rounds%gpu_shares > 0 )then
                        do f = 1,nfits
                            if( .not.associated(fits(f)%mstep%insertion) .or. associated(fits(f)%mstep%solver) ) &
                                &THROW_HARD('FLEX GPU worker requires insertion only in the M-step')
                        end do
                        if( .not.fits(1)%pass%estep%active ) THROW_HARD('FLEX GPU worker requires the E-step')
                    endif
                    ! a worker ships its accumulators and stops: no master tail runs here
                    if( associated(rounds%report) ) call rounds%report(rounds%sizes,'worker')
                    call write_worker_parts(params, fits, nfits, rounds)
                    call bench%stop('write worker part')
                    if( associated(rounds%report) ) call rounds%report(rounds%sizes,'write')
                    call report_iteration
                    call xfsc_teardown(xfctx)
                    return
                endif
            endif
            do f = 1, nfits
                call update_mixture(fits(f), it_eff)
            end do
            ! ---- per-fit master tails ----
            do f = 1, nfits
                if( nfits == 2 )then
                    write(logfhandle,'(A,A,A,I0)') '>>> FLEX_PCA PAIRED FIT ', merge('A','B',f==1), &
                        &' master tail, it=', it_eff
                    call flush(logfhandle)
                    xtag = merge('  fit=A','  fit=B', f == 1)
                else
                    xtag = ''
                endif
                ! crossfsc per-iteration prep: the harvest flag for the writer payloads (H from the
                ! rho pair diagonals pre-ridge, internal FSC + Gamma) and the per-fit SSNR ridge
                ! from record t-1 (applied by iter_finish just before the coupled solves; fit X's
                ! ridge maps the record through fit X's side of the signed permutation with fit X's
                ! own H, keyed off fit%spec%id; on scaffolding
                ! records the arms degrade to arm 0 and log it)
                if( xfctx%l_any ) call xfsc_prep_iter(xfctx, params, fits(f), it_eff, xtag)
                ! merge stash: raw last-iteration statistics, BEFORE iter_finish ridges rho /
                ! solves the numerators in place / frees the accumulators. Every iteration
                ! overwrites -- any iteration can turn out to be the last.
                if( l_merge_stash ) call fits(f)%merge_stash
                call bench%lap('cross FSC and merge snapshot')
                call fits(f)%iter_finish(params, it_eff, nthr)
                call bench%lap('solve and basis update')
                if( nfits == 2 )then
                    write(logfhandle,'(A,A,A,I0,A,I0,A,ES12.4)') '>>> FLEX_PCA PAIRED FIT ', &
                        &merge('A','B',f==1), ' it=', it_eff, '  refined dim=', fits(f)%model%ncomp, &
                        &'  max var=', maxval(fits(f)%model%eigvals)
                    call flush(logfhandle)
                endif
            end do
            if( nfits == 2 )then
                ! the cross-fit comparison + artifact record + stopping series: one honest paired=1
                ! record per iteration from the two fits' realized bases and stashed payloads
                if( xfctx%l_writer ) call xfsc_paired_record(xfctx, params, fits, it_eff)
                write(logfhandle,'(A,I0,A,I0,A,F8.1)') '>>> FLEX_PCA PAIRED ITER ', it_eff, ' / ', &
                    &niters_eff, '  seconds=', toc(t_it)
            else
                write(logfhandle,'(A,I0,A,ES12.4,A,ES12.4,A,F8.1)') '>>> FLEX_PCA PROBE ITER ',it_eff, &
                    &' refined dim=',real(fits(1)%model%ncomp),' max var=',maxval(fits(1)%model%eigvals),' seconds=',toc(t_it)
            endif
            call flush(logfhandle)
            call bench%stop('cross fit diagnostics')
            if( associated(rounds%report) ) call rounds%report(rounds%sizes,'solve')
            call report_iteration
            if( rounds%sizes%gpu_master ) call fits(1)%pass%finish_solve('round')
            ! exit when EVERY fit has converged (a converged fit keeps updating until then)
            if( all(fits(1:nfits)%history%l_converged) )then
                if( nfits == 2 )then
                    write(logfhandle,'(A,I0,A)') '>>> FLEX_PCA PAIRED converged after ', it_eff, &
                        &' iterations (both fits)'
                else
                    write(logfhandle,'(A,I0,A,F9.6)') '>>> FLEX_PCA PROBE converged after ',it_eff, &
                        &' iterations: rank-1 basis cosine vs previous >= ',fits(1)%spec%conv_thresh
                endif
                call flush(logfhandle)
                exit
            endif
        end do
        call xfsc_teardown(xfctx)

    contains

        subroutine size_iteration
            integer :: j
            rounds%sizes%stage = 'paired'
            if( nfits == 1 )then
                rounds%sizes%stage = 'probe'
                ! A worker receives the stage stamp and loads the basis before the fit is constructed.
                if( rounds%is_worker() )then
                    if( params%stage == PCA_STAGE_FULLSET ) rounds%sizes%stage = 'joint'
                else if( fits(1)%spec%fprefix%to_char() == 'flex_pca_fullset_pc' )then
                    rounds%sizes%stage = 'joint'
                endif
            endif
            if( .not. associated(rounds%report) ) return
            rounds%sizes%iter = it_eff
            rounds%sizes%nfits = nfits
            rounds%sizes%sym = build%pgrpsyms%get_nsym()
            rounds%sizes%team = nthr
            rounds%sizes%plane = bench%plane_bytes
            rounds%sizes%cache = 0
            if( plane_store%cache_in_use() ) rounds%sizes%cache = plane_cache_bytes(params%box_crop)
            do j = 1, nfits
                associate( s=>rounds%sizes%fit(j), fit=>fits(j), op=>fits(j)%mstep%pcg )
                    s = bench%bank(j)
                    s%rank = ranks(j)
                    s%rows = fit%spec%npp
                    s%mixture = fit%spec%kmix
                    s%slots = op%get_npk()
                    s%expanded = op%get_nexp()
                    s%lattice = op%lattice_bytes()
                    associate( m=>fit%mstep )
                        s%packed = 4*(size(m%kpk_e,kind=int64)+size(m%kpk_o,kind=int64))+ &
                            &8*(size(m%rpk_e,kind=int64)+size(m%rpk_o,kind=int64))
                        if( allocated(m%kacc_e) ) s%accum = 4*(size(m%kacc_e,kind=int64)+size(m%kacc_o,kind=int64))+ &
                            &8*(size(m%racc_e,kind=int64)+size(m%racc_o,kind=int64))
                    end associate
                end associate
            end do
        end subroutine size_iteration

        subroutine report_iteration
            integer :: j, u
            if( .not. L_BENCH_GLOB ) return
            call bench%report(u, 'FLEX_FIT', params, rounds, it_eff)
            write(u,'(a)') 'stage : '//trim(rounds%sizes%stage)
            call write_flex_backends(u, nfits, count([(associated(fits(j)%mstep%insertion),j=1,nfits)]), &
                &count([(associated(fits(j)%mstep%solver),j=1,nfits)]), rounds%is_worker(), l_distr, fits(1)%pass)
            if( rounds%sizes%gpu_worker ) call fits(1)%pass%traffic%write_bench(u,'worker')
            write(u,'(a,i0)') 'fits : ', nfits
            write(u,'(a,i0)') 'particles : ', sum(fits%spec%npp)
            write(u,'(a,i0)') 'valid particles : ', sum(fits%iter%nval)
            write(u,'(a,l1)') 'plane cache : ', plane_store%cache_in_use()
            call plane_store%write_bench(u)
            if( .not. l_distr )then
                write(u,'(a,f0.6)') 'nested plane read (s) : ', bench%read_sec
                write(u,'(a,f0.6)') 'nested plane preparation (s) : ', bench%prep_sec
                write(u,'(a)') '*** THREAD-SECONDS (E-step) ***'
                do j = 1, nfits
                    associate( diag => fits(j)%diag )
                        write(u,'(a,i0,a,f0.6)') 'fit ', j, ' bank : ', sum(diag%sec_bank_thr)
                        write(u,'(a,i0,a,f0.6)') 'fit ', j, ' ring : ', sum(diag%sec_ring_thr)
                        write(u,'(a,i0,a,f0.6)') 'fit ', j, ' exact low k : ', sum(diag%sec_exact_thr)
                        write(u,'(a,i0,a,f0.6)') 'fit ', j, ' solve and residual : ', sum(diag%sec_solve_thr)
                    end associate
                end do
            endif
            call fclose(u)
            do j = 1, nfits
                associate( fit => fits(j), op => fits(j)%mstep%pcg )
                    call op%bench%report(u, 'FLEX_MSTEP', params, rounds, it_eff)
                    write(u,'(a)') 'stage : '//trim(rounds%sizes%stage)
                    write(u,'(a,i0)') 'fit : ', j
                    write(u,'(a,i0)') 'components : ', ranks(j)
                    write(u,'(a,i0)') 'pairs : ', op%get_npairs()
                    if( rounds%is_worker() )then
                        associate( s=>rounds%sizes%fit(j) )
                            write(u,'(a,i0)') 'packed slots : ', s%slots
                            write(u,'(a,i0)') 'expanded slots : ', s%expanded
                            write(u,'(a,i0)') 'bank directions : ', s%dirs
                            write(u,'(a,i0)') 'polar samples : ', s%polar
                            write(u,'(a,i0)') 'plane area : ', s%area
                            write(u,'(a,i0)') 'exact samples : ', s%low
                            write(u,'(a,i0)') 'rings : ', s%rings
                            write(u,'(a,i0)') 'polar rings : ', s%band
                        end associate
                    endif
                    write(u,'(a,i0)') 'particles : ', fit%spec%npp
                    write(u,'(a,i0)') 'valid particles : ', fit%iter%nval
                    write(u,'(a,i0)') 'packed sums (bytes) : ', int(2.d0*(op%bytes_packed()+op%bytes_rhs_packed()),kind=int64)
                    if( .not. rounds%is_worker() )then
                        write(u,'(a,i0)') 'even PCG iterations : ', fit%mstep%pcg_iters(1)
                        write(u,'(a,i0)') 'odd PCG iterations : ', fit%mstep%pcg_iters(2)
                        write(u,'(a,es14.6)') 'even relative residual : ', fit%mstep%pcg_residual(1)
                        write(u,'(a,es14.6)') 'odd relative residual : ', fit%mstep%pcg_residual(2)
                    endif
                    if( associated(fit%mstep%solver) )then
                        write(u,'(a,i0)') 'solve peak bound (bytes) : ', fit%mstep%solver%peak_bound
                    endif
                    if( .not. l_distr )then
                        if( allocated(fit%mstep%kacc_e) )then
                            write(u,'(a,i0)') 'accumulators (bytes) : ', int(2.d0*(op%bytes_accum()+op%bytes_rhs_accum()),kind=int64)
                        else if( associated(fit%mstep%insertion) )then
                            associate( ins => fit%mstep%insertion )
                                write(u,'(a)') 'accumulators (bytes) : 0'
                                write(u,'(a)') 'insertion timing : Gram includes RHS, fold includes packed fetch'
                                write(u,'(a,i0)') 'insertion paired peak bound (bytes) : ', ins%peak_bound
                                write(u,'(a,i0)') 'insertion resident room (bytes) : ', ins%room
                            end associate
                        endif
                    endif
                    call fclose(u)
                end associate
            end do
        end subroutine report_iteration

    end subroutine fit_engine_iterate

    ! One distributed E-step round on the master: stamp the probe-state file(s) a relaunched
    ! worker loads (the basis volumes are already on disk under each fit's prefix from the
    ! previous iter_finish / the data-free init), run ONE qsys round carrying the iteration, the
    ! budget and the fit count in job_descr, then fold every worker's part into the fits'
    ! accumulators. A single fit always stamps the default meta (the worker reads that one; the
    ! FULLSET stage selects the full-set basis namespace); the paired fits stamp their own.
    subroutine dispatch_round( params, fits, nfits, it_eff, niters_eff, rounds, bench )
        type(fit_bench),        intent(inout) :: bench
        class(flex_pca_rounds), intent(inout) :: rounds
        class(parameters),      intent(inout) :: params
        integer,                intent(in)    :: nfits, it_eff, niters_eff
        type(flex_probe_fit),   intent(inout) :: fits(nfits)
        integer :: f, stage
        stage = PCA_STAGE_PROBE
        if( fits(1)%spec%fprefix%to_char() == 'flex_pca_fullset_pc' ) stage = PCA_STAGE_FULLSET
        call exchange_prior(COV_PROBE_META//'.prior', fits, stage, it_eff, reading=.false.)
        if( nfits == 2 )then
            do f = 1, 2
                call save_probe_state(fits(f)%model%ncomp, fits(f)%model%eigvals, fits(f)%model%sig2_eff, &
                    &fname=fits(f)%spec%meta_fname%to_char())
            end do
            call rounds%run_stage(params, flex_stage_request(stage=PCA_STAGE_PROBE, &
                &label='paired probe iteration', which_iter=it_eff, maxits=niters_eff, nfits=2))
            call bench%lap('dispatch and wait')
            if( associated(rounds%report) ) call rounds%report(rounds%sizes,'barrier')
            call paired_reduce_parts(params, fits, rounds=rounds)
        else
            call save_probe_state(fits(1)%model%ncomp, fits(1)%model%eigvals, fits(1)%model%sig2_eff)
            ! the joint fit after the merge refines the full-set basis, not fit A's
            if( stage == PCA_STAGE_FULLSET )then
                call rounds%run_stage(params, flex_stage_request(stage=PCA_STAGE_FULLSET, &
                    &label='joint-fit iteration', which_iter=it_eff, maxits=niters_eff, nfits=1))
            else
                call rounds%run_stage(params, flex_stage_request(stage=PCA_STAGE_PROBE, &
                    &label='probe iteration', which_iter=it_eff, maxits=niters_eff, nfits=1))
            endif
            call bench%lap('dispatch and wait')
            if( associated(rounds%report) ) call rounds%report(rounds%sizes,'barrier')
            call reduce_single_fit_parts(params, fits(1), rounds)
        endif
        call del_file(COV_PROBE_META//'.prior')
    end subroutine dispatch_round

    ! Distributed master, single fit: fold every worker's part into the fit's accumulators
    ! (the MCFA reduce buffers sized to the current rank first; the fit's own accumulators fold
    ! in place -- borrowed into the payload value, never copied).
    subroutine reduce_single_fit_parts( params, fit, rounds )
        class(parameters),      intent(in)    :: params
        type(flex_probe_fit),   intent(inout) :: fit
        class(flex_pca_rounds), intent(inout) :: rounds
        type(flex_probe_part) :: part
        call probe_part_borrow(part, fit)
        call reduce_probe_parts(params, rounds, part)
        call probe_part_restore(part, fit)
        call part%kill
    end subroutine reduce_single_fit_parts

    ! A worker's part for this iteration: one container holding one fit, or both fits'
    ! accumulator blocks in fit order for the paired engine.
    subroutine write_worker_parts( params, fits, nfits, rounds )
        class(parameters),      intent(in)    :: params
        integer,                intent(in)    :: nfits
        type(flex_probe_fit),   intent(inout) :: fits(nfits)
        class(flex_pca_rounds), intent(inout) :: rounds
        type(flex_probe_part) :: part
        type(string)          :: pfname, tmp_fname
        integer               :: f, funit
        pfname = rounds%part_fname('probe', params%part, params%numlen)
        call open_probe_part_write(pfname, nfits, funit, tmp_fname)
        do f = 1, nfits
            call probe_part_borrow(part, fits(f))
            call write_probe_part_fit(funit, part)
            call probe_part_restore(part, fits(f))
            call part%kill
        end do
        call close_probe_part_write(funit, tmp_fname, pfname)
        if( nfits == 2 )then
            write(logfhandle,'(A,I0,A,I0,A,I0)') '>>> FLEX_PCA PAIRED WORKER part=', params%part, &
                &'  wrote paired part: valid A=', fits(1)%iter%nval, '  B=', fits(2)%iter%nval
            call flush(logfhandle)
        endif
        call pfname%kill
    end subroutine write_worker_parts

    ! Temporary companion to the published scalar metadata. Close before dispatch and keep
    ! until the barrier. Workers need only the four posterior factors from the frozen prior.
    module subroutine exchange_prior( fname, fits, stage, iteration, reading )
        character(len=*),     intent(in)    :: fname
        type(flex_probe_fit), intent(inout) :: fits(:)
        integer,              intent(in)    :: stage, iteration
        logical,              intent(in)    :: reading
        integer :: u, ios, f, header(4), identity(3), n, k
        logical :: active
        if( reading )then
            call fopen(u, file=string(fname), access='STREAM', action='READ', status='OLD', iostat=ios)
            call fileiochk('open FLEX prior', ios)
            read(u,iostat=ios) header
            call fileiochk('read FLEX prior header', ios)
            if( any(header /= [PROBE_PART_VERSION,stage,iteration,size(fits)]) ) THROW_HARD('wrong FLEX prior round')
        else
            call fopen(u, file=string(fname), access='STREAM', action='WRITE', status='REPLACE', iostat=ios)
            call fileiochk('create FLEX prior', ios)
            write(u,iostat=ios) PROBE_PART_VERSION, stage, iteration, size(fits)
            call fileiochk('write FLEX prior header', ios)
        endif
        do f = 1, size(fits)
            associate( h => fits(f)%history, s => fits(f)%spec )
                n = fits(f)%model%ncomp
                k = s%kmix
                if( reading )then
                    read(u,iostat=ios) identity, s%npp_global, active
                    call fileiochk('read FLEX prior identity', ios)
                    if( any(identity /= [s%id,n,k]) .or. s%npp_global < s%npp ) THROW_HARD('wrong FLEX prior fit')
                    if( allocated(h%mix_Ominv) ) deallocate(h%mix_Ominv, h%mix_Omxi, h%mix_xiOx, h%mix_lpi)
                    h%l_mix_active = active
                    if( active )then
                        allocate(h%mix_Ominv(n,n), h%mix_Omxi(n,k), h%mix_xiOx(k), h%mix_lpi(k))
                        read(u,iostat=ios) h%mix_Ominv, h%mix_Omxi, h%mix_xiOx, h%mix_lpi
                        call fileiochk('read FLEX prior factors', ios)
                    endif
                else
                    write(u,iostat=ios) s%id, n, k, s%npp, h%l_mix_used
                    call fileiochk('write FLEX prior identity', ios)
                    if( h%l_mix_used )then
                        write(u,iostat=ios) h%mix_Ominv, h%mix_Omxi, h%mix_xiOx, h%mix_lpi
                        call fileiochk('write FLEX prior factors', ios)
                    endif
                endif
            end associate
        end do
        call fclose(u)
    end subroutine exchange_prior

end submodule simple_flex_probe_fit_engine
