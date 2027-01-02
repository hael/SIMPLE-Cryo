!@descr: flex_pca: the fit engine: one master loop for single, paired and worker fits, the distributed round, its parts' publication and fold
submodule (simple_flex_probe_fit) simple_flex_probe_fit_engine
!$ use omp_lib,                    only: omp_get_max_threads
use simple_core_module_api,        only: del_file, dtiny, fclose, fileiochk, fopen, logfhandle, tic, timer_int_kind, toc
use, intrinsic :: iso_fortran_env, only: int64
use simple_flex_pca_plane_cache,   only: plane_cache_bytes
use simple_defs,                   only: L_BENCH_GLOB
use simple_flex_pca_stages,        only: flex_stage_request, PCA_STAGE_PROBE, PCA_STAGE_FULLSET
use simple_flex_pca_basis,         only: save_probe_state, COV_PROBE_META
use simple_flex_pca_util,          only: cov_stage_subsample
use simple_flex_pca_fit_types,     only: probe_part_borrow, probe_part_restore, PROBE_PART_FAMILY
use simple_part_exchange,          only: part_slot
use simple_part_layout,            only: part_layout
implicit none
#include "simple_local_flags.inc"

contains

    ! The slots of a round's parts (item 1 of each part): every part holds the fits in fit order, each at that part's
    ! rows of the fit, at the sums the master's parts hold
    module subroutine probe_part_layouts( rounds, parts, layouts )
        class(flex_pca_rounds),         intent(in)    :: rounds
        type(flex_probe_part),          intent(in)    :: parts(:)
        type(part_layout), allocatable, intent(inout) :: layouts(:,:)
        integer :: ipart, f
        if( allocated(layouts) ) deallocate(layouts)
        allocate(layouts(1,rounds%nparts()))
        do ipart = 1, rounds%nparts()
            call layouts(1,ipart)%new(PROBE_PART_FAMILY)
            do f = 1, size(parts)
                call parts(f)%add_fields(layouts(1,ipart), f, rounds%part_rows(ipart, parts(f)%pinds))
            end do
        end do
    end subroutine probe_part_layouts

    ! A worker's part through the round's exchange (to its part file on files): its fits in fit order, each at the
    ! worker's rows; bench laps the packing before the publication
    module subroutine publish_probe_part( rounds, parts, part, numlen, bench )
        class(flex_pca_rounds),    intent(inout) :: rounds
        type(flex_probe_part),     intent(in)    :: parts(:)
        integer,                   intent(in)    :: part, numlen
        type(fit_bench), optional, intent(inout) :: bench
        type(part_layout) :: layout
        type(part_slot)   :: slot
        integer           :: f
        call layout%new(PROBE_PART_FAMILY)
        do f = 1, size(parts)
            call parts(f)%add_fields(layout, f, size(parts(f)%pinds))
        end do
        call rounds%exch%create_slot(part, 1, layout, rounds%part_fname('probe', part, numlen), slot)
        do f = 1, size(parts)
            call parts(f)%publish_fit(slot, f)
        end do
        if( present(bench) ) call bench%lap('pack worker part')
        call slot%publish()
        call slot%kill()
        call layout%kill
    end subroutine publish_probe_part

    ! Master-side fold of a sealed round: every part's fits into the parts' sums (the fits' own, borrowed), the parts
    ! in ascending order, one part's slot open at a time, then every fit's rows complete
    module subroutine fold_probe_parts( rounds, parts, layouts, numlen )
        class(flex_pca_rounds), intent(inout) :: rounds
        type(flex_probe_part),  intent(inout) :: parts(:)
        type(part_layout),      intent(in)    :: layouts(:,:)
        integer,                intent(in)    :: numlen
        type(part_slot)         :: slot
        integer                 :: ipart, f
        integer(timer_int_kind) :: t_red
        t_red = tic()
        do ipart = 1, rounds%nparts()
            call rounds%exch%open_slot(ipart, 1, layouts(1,ipart), rounds%part_fname('probe', ipart, numlen), slot)
            do f = 1, size(parts)
                call parts(f)%add_fit(slot, f)
            end do
            call slot%kill()
        end do
        do f = 1, size(parts)
            if( parts(f)%nrows /= size(parts(f)%pinds) ) THROW_HARD('incomplete probe selection')
        end do
        if( size(parts) == 2 )then
            write(logfhandle,'(A,I0,A,I0,A,I0,A,F8.1)') '>>> FLEX_PCA reduced paired parts=', &
                &rounds%nparts(), '  valid A=', parts(1)%nval, '  valid B=', parts(2)%nval, '  seconds=', toc(t_red)
        else
            write(logfhandle,'(A,I0,A,I0,A,F8.1)') '>>> FLEX_PCA reduced probe parts=',rounds%nparts(), &
                &'  valid particles=',parts(1)%nval,'  seconds=',toc(t_red)
        endif
        call flush(logfhandle)
    end subroutine fold_probe_parts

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
                    &rounds%nparts(), ' parts, one part of both fits per worker through the exchange, per-fit fold'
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
            if( l_distr )then
                rounds%sizes%gpu_master = associated(fits(1)%mstep%solver)
                if( rounds%sizes%gpu_master ) rounds%sizes%solve_room = fits(1)%mstep%solver%room
            endif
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
                    call publish_worker_part(params, fits, nfits, rounds, bench)
                    call bench%stop('publish worker part')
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
    ! budget and the fit count in job_descr, its parts' slots laid out from the fits' sums, then
    ! fold every worker's part into the fits' accumulators (borrowed into the parts, never copied)
    ! and end the round's pass. A single fit always stamps the default meta (the worker reads that
    ! one; the FULLSET stage selects the full-set basis namespace); the paired fits stamp their own.
    subroutine dispatch_round( params, fits, nfits, it_eff, niters_eff, rounds, bench )
        type(fit_bench),        intent(inout) :: bench
        class(flex_pca_rounds), intent(inout) :: rounds
        class(parameters),      intent(inout) :: params
        integer,                intent(in)    :: nfits, it_eff, niters_eff
        type(flex_probe_fit),   intent(inout) :: fits(nfits)
        type(part_layout), allocatable :: layouts(:,:)
        type(flex_probe_part)    :: parts(nfits)
        type(flex_stage_request) :: req
        integer                  :: f, stage
        stage = PCA_STAGE_PROBE
        if( fits(1)%spec%fprefix%to_char() == 'flex_pca_fullset_pc' ) stage = PCA_STAGE_FULLSET
        call exchange_prior(COV_PROBE_META//'.prior', fits, stage, it_eff, reading=.false.)
        if( nfits == 2 )then
            do f = 1, 2
                call save_probe_state(fits(f)%model%ncomp, fits(f)%model%eigvals, fits(f)%model%sig2_eff, &
                    &fname=fits(f)%spec%meta_fname%to_char())
            end do
            req = flex_stage_request(stage=PCA_STAGE_PROBE, label='paired probe iteration', which_iter=it_eff, &
                &maxits=niters_eff, nfits=2)
        else
            call save_probe_state(fits(1)%model%ncomp, fits(1)%model%eigvals, fits(1)%model%sig2_eff)
            ! the joint fit after the merge refines the full-set basis, not fit A's
            if( stage == PCA_STAGE_FULLSET )then
                req = flex_stage_request(stage=PCA_STAGE_FULLSET, label='joint-fit iteration', which_iter=it_eff, &
                    &maxits=niters_eff, nfits=1)
            else
                req = flex_stage_request(stage=PCA_STAGE_PROBE, label='probe iteration', which_iter=it_eff, &
                    &maxits=niters_eff, nfits=1)
            endif
        endif
        do f = 1, nfits
            call probe_part_borrow(parts(f), fits(f))
        end do
        call probe_part_layouts(rounds, parts, layouts)
        call rounds%run_stage(params, req, layouts)
        call bench%lap('dispatch and wait')
        if( associated(rounds%report) ) call rounds%report(rounds%sizes,'barrier')
        call fold_probe_parts(rounds, parts, layouts, params%numlen)
        call rounds%exch%finish_pass()
        do f = 1, nfits
            call probe_part_restore(parts(f), fits(f))
            call parts(f)%kill
        end do
        deallocate(layouts)
        call del_file(COV_PROBE_META//'.prior')
    end subroutine dispatch_round

    ! A worker's part for this iteration: its fits' sums, borrowed, through the round's exchange
    subroutine publish_worker_part( params, fits, nfits, rounds, bench )
        class(parameters),      intent(in)    :: params
        integer,                intent(in)    :: nfits
        type(flex_probe_fit),   intent(inout) :: fits(nfits)
        class(flex_pca_rounds), intent(inout) :: rounds
        type(fit_bench),        intent(inout) :: bench
        type(flex_probe_part) :: parts(nfits)
        integer               :: f
        do f = 1, nfits
            call probe_part_borrow(parts(f), fits(f))
        end do
        call publish_probe_part(rounds, parts, params%part, params%numlen, bench)
        do f = 1, nfits
            call probe_part_restore(parts(f), fits(f))
            call parts(f)%kill
        end do
        if( nfits == 2 )then
            write(logfhandle,'(A,I0,A,I0,A,I0)') '>>> FLEX_PCA PAIRED WORKER part=', params%part, &
                &'  wrote paired part: valid A=', fits(1)%iter%nval, '  B=', fits(2)%iter%nval
            call flush(logfhandle)
        endif
    end subroutine publish_worker_part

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
            if( any(header /= [PROBE_PRIOR_VERSION,stage,iteration,size(fits)]) ) THROW_HARD('wrong FLEX prior round')
        else
            call fopen(u, file=string(fname), access='STREAM', action='WRITE', status='REPLACE', iostat=ios)
            call fileiochk('create FLEX prior', ios)
            write(u,iostat=ios) PROBE_PRIOR_VERSION, stage, iteration, size(fits)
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
