!@descr: flex_pca application: the phase order of a run and the worker's stage dispatch
!
! One object per process. The master/shared-memory run is prepare -> obtain_embedding ->
! infer_states -> publish over one flex_run_session, which owns every
! value that outlives a phase (selection, mean and basis, embedding and its moments, the state
! table) and frees them once. The worker runs exactly one stage body. Distribution goes through
! the rounds object the strategy hands in; supported configuration comes from `parameters`.
module simple_flex_pca_application
use simple_core_module_api,          only: del_file, dp, dtiny, fdim, int2str_pad, kbwinsz, logfhandle, mrc_ext, &
    &simple_exception, string, tic, timer_int_kind, tiny, toc
use simple_flex_gpu_pass,            only: flex_gpu_pass
use simple_gpu_traffic,              only: gpu_traffic
use simple_flex_bench,               only: flex_bench
use simple_defs,                     only: L_BENCH_GLOB
use simple_fileio,                   only: fclose, file_exists
use simple_syslib,                   only: get_node_mem_available_bytes
use simple_flex_pca_records,         only: flex_fit_model, flex_selection
use simple_builder,                  only: builder
use simple_cmdline,                  only: cmdline
use simple_flex_pca_planes,          only: flex_plane_store, plane_preparation_key
use simple_flex_pca_rounds,          only: flex_pca_rounds
use simple_flex_pca_embedding_io,    only: write_embedding_cache, read_embedding_cache
use simple_flex_pca_state_service,   only: apply_latent_deconvolution, prune_underpopulated_states, &
    &place_states_with_population_floor, infile_path
use simple_flex_pca_delivery_3d,     only: deliver_latent_readouts, write_covariance_tables, &
    &write_covariance_eigenvolumes, write_covariance_manifest
use simple_flex_pca_project_gateway, only: validate_covariance_inputs, load_and_validate_sigma, &
    &write_state_weight_set, write_discrete_state_project, deliver_state_maps, register_embedding_artifact
use simple_flex_pca_stages,          only: flex_stage_request, PCA_STAGE_EMBED, PCA_STAGE_PROBE, PCA_STAGE_FULLSET
use simple_flex_pca_run_types,       only: flex_run_session
use simple_flex_pca_coupled_op,      only: flex_support_environment
use simple_flex_pca_basis,           only: estimate_covariance_mean, &
    &align_basis_to_reference, save_probe_state
use simple_flex_pca_embed,           only: embed_latents_with_contrast
use simple_flex_pca_fit_driver,      only: run_flex_pca_paired, probe_worker_pass, embed_worker_pass
use simple_image,                    only: image
use simple_parameters,               only: parameters
use simple_flex_pca_weights,         only: build_covariance_state_weights
use simple_flex_pca_targets,         only: component_reliability_proxy
use, intrinsic :: iso_fortran_env,   only: int64
implicit none
private
#include "simple_local_flags.inc"

public :: flex_pca_application
public :: run_all_flex_pca_application_tests, run_all_flex_device_tests, run_flex_estep_phantom

integer,          parameter :: MIN_NSTATES       = 3
! the share of the node's available memory a process that was given no room may hold prepared planes in
integer(int64),   parameter :: PLANES_ROOM_DENOM = 4
! the parts' files of prepared planes
character(len=*), parameter :: PLANES_PART       = 'planes'

type :: flex_pca_application
    class(flex_gpu_pass),           allocatable :: gpu
    type(flex_bench)                            :: bench
    type(flex_run_session),         allocatable :: sess
    type(flex_plane_store),         allocatable :: plane_store
    type(flex_support_environment), allocatable :: rec_env
    logical                                     :: plan_delivery = .false.  ! the state maps' lanes are planned apart from the fit's
    integer(int64)                              :: planes_room   = -1_int64 ! the bytes prepared planes may be held in: 0 none, below 0 a share of the node's
  contains
    procedure          :: run        => app_run
    procedure          :: run_worker => execute_worker_stage
    procedure          :: kill       => app_kill
    procedure, private :: prepare, obtain_embedding, infer_states, publish
    procedure, private :: resume_from_cache, embed_all, gather_planes
end type flex_pca_application

interface
    ! white-box tests (submodule simple_flex_pca_application_tester, built only with BUILD_TESTS=ON)
    module subroutine run_flex_estep_phantom( checked )
        class(flex_gpu_pass), allocatable, intent(inout) :: checked
    end subroutine run_flex_estep_phantom
    module subroutine run_all_flex_device_tests()
    end subroutine run_all_flex_device_tests
    module subroutine run_all_flex_pca_application_tests()
    end subroutine run_all_flex_pca_application_tests
end interface

contains

    ! The master / shared-memory run: the four phases in order, then the session is released
    subroutine app_run( self, params, build, cline, rounds )
        class(flex_pca_application), intent(inout) :: self
        class(flex_pca_rounds),      intent(inout) :: rounds
        type(parameters),            intent(inout) :: params
        type(builder),               intent(inout) :: build
        class(cmdline),              intent(inout) :: cline
        type(gpu_traffic) :: traffic
        integer           :: u, particles, ncomp, nstates
        logical           :: cached, resumed, maps
        call self%bench%new
        if( .not. allocated(self%sess) ) allocate(self%sess)
        if( .not. allocated(self%plane_store) ) allocate(self%plane_store)
        if( .not. allocated(self%rec_env) ) allocate(self%rec_env)
        call self%rec_env%new(params%mskfile, params%box, params%smpd, &
            &params%mskdiam, params%box_crop, params%smpd_crop)
        call self%bench%lap('support')
        call self%prepare(params, build, cline, rounds)
        cached = self%plane_store%cache_in_use()
        call self%bench%lap('plane cache and settings')
        call self%obtain_embedding(params, build, rounds)
        if( associated(rounds%report) ) call rounds%report(rounds%sizes,'embedding')
        call self%bench%lap('deconvolved readouts')
        call self%infer_states(params, build, cline)
        call self%bench%lap('placement and pruning')
        if( associated(rounds%report) ) call rounds%report(rounds%sizes,'states')
        if( self%sess%l_state_rec ) rounds%sizes%states = self%sess%states%nstates
        call self%publish(params, build, rounds)
        call self%bench%lap('manifest')
        if( associated(rounds%report) ) call rounds%report(rounds%sizes,'publication')
        particles = self%sess%sel%nptcls
        ncomp = self%sess%model%ncomp
        nstates = self%sess%states%nstates
        resumed = self%sess%l_resume
        maps = self%sess%l_state_rec
        if( allocated(self%gpu) ) traffic = self%gpu%traffic
        call self%kill
        call self%bench%stop('release')
        if( L_BENCH_GLOB )then
            call self%bench%report(u, 'FLEX_PCA', params, rounds)
            write(u,'(a,i0)') 'particles : ', particles
            write(u,'(a,i0)') 'components : ', ncomp
            write(u,'(a,i0)') 'states : ', nstates
            write(u,'(a,l1)') 'resume : ', resumed
            write(u,'(a,l1)') 'plane cache : ', cached
            write(u,'(a,l1)') 'UMAP : ', params%l_umap
            write(u,'(a,l1)') 'state reconstruction : ', maps
            if( .not. resumed .and. (.not. rounds%distributed() .or. rounds%solve_on_gpu) ) call traffic%write_bench(u, 'fit')
            call fclose(u)
        endif
        call self%bench%kill
    end subroutine app_run

    subroutine app_kill( self )
        class(flex_pca_application), intent(inout) :: self
        if( allocated(self%gpu) )then
            call self%gpu%kill
            deallocate(self%gpu)
        endif
        if( allocated(self%rec_env) )then
            call self%rec_env%kill
            deallocate(self%rec_env)
        endif
        if( allocated(self%plane_store) )then
            call self%plane_store%kill
            deallocate(self%plane_store)
        endif
        if( allocated(self%sess) )then
            call self%sess%kill
            deallocate(self%sess)
        endif
    end subroutine app_kill

    ! Selection, sigma, planes and the derived state settings
    subroutine prepare( self, params, build, cline, rounds )
        class(flex_pca_application), intent(inout) :: self
        class(flex_pca_rounds),      intent(inout) :: rounds
        type(parameters),            intent(inout) :: params
        type(builder),               intent(inout) :: build
        class(cmdline),              intent(inout) :: cline
        associate( sess => self%sess )
            call validate_covariance_inputs(params, cline%defined('vol1'), cline%defined('pindfile'), &
                &build, sess%sel%pinds, sess%sel%nptcls, rounds=rounds)
            sess%l_resume       = cline%defined('infile')
            sess%l_paired_states = .false.
            sess%l_pop_floor     = .false.
            sess%neigs_req  = max(1, min(48, params%neigs))
            ! npreimages = the state ceiling (>= MIN_NSTATES)
            sess%states%nstates = max(MIN_NSTATES, params%npreimages)
            ! distributed master: one particle-index list per part, shipped as pindfile= (no-op otherwise)
            call rounds%plan_partitions(params, build, cline, sess%sel%pinds, sess%neigs_req, sess%states%nstates)
            call self%bench%lap('selection and partitioning')
            call load_and_validate_sigma(params, build, cline, sess%sigma_loaded, rounds=rounds)
            call self%bench%lap('sigma')
            ! a shared-memory run holds its prepared planes across every pass. A distributed run's parts leave
            ! theirs as part files for one another's later rounds and the master's embedding: none from before this run
            ! the plane cache is built once by the process that owns the run (workers adopt it)
            call self%plane_store%ensure_cache(params, build, sess%sel%pinds, sess%sel%nptcls)
            if( rounds%distributed() )then
                call drop_plane_parts(params, rounds)
            else
                call self%plane_store%enable(build%spproj_field%get_noris(), sess%sel%pinds, &
                    &plane_preparation_key(params, build), held_planes_room(self))
            endif
            ! the minimum effective sample size of a delivered state: the occupancy floor that decides
            ! whether a state is reconstructed at all
            sess%min_neff = max(20, min(sess%sel%nptcls, params%min_neff))
            if( params%state_axis < 0 ) THROW_HARD('state_axis must be 0 (the mixture''s clusters) or a latent component index')
            sess%state_axis = params%state_axis ! 0 the deconvolution mixture's clusters, >=1 a mixture along that component
            ! nkern decouples the number of components the STATE STAGE uses from neigs, the number estimated.
            sess%nkern      = params%nkern
            if( sess%nkern <= 0 ) sess%nkern = ishft(huge(1), -1) ! clamped against ncomp once the fit is known
            sess%col_sep    = max(1, params%column_separation)

            write(logfhandle,'(A,I0,A,I0)') '>>> FLEX_PCA particles=',sess%sel%nptcls, &
                &' requested_components=',sess%neigs_req
            write(logfhandle,'(A,L1,A,I0,A,I0)') '>>> FLEX_PCA sigma_whitened=',sess%sigma_loaded, &
                &' state_axis=',sess%state_axis,' minimum_state_neff=',sess%min_neff
            ! A low-pass finer than the working Nyquist (2*smpd_crop) cannot be honoured
            if( params%lp <= 2.0*params%smpd_crop + TINY )then
                write(logfhandle,'(A,F8.3,A,F8.3,A)') '>>> FLEX_PCA WARNING: lp=',params%lp, &
                    &' A is at or beyond the working Nyquist (2*smpd_crop=',2.0*params%smpd_crop, &
                    &' A); NO low-pass will be applied and the covariance is estimated to Nyquist.'
                write(logfhandle,'(A)') '>>> FLEX_PCA WARNING: increase lp or decrease box_crop/smpd_crop.'
            else
                write(logfhandle,'(A,F8.3,A,I0)') '>>> FLEX_PCA covariance band: lp=',params%lp, &
                    &' A, kstop=',max(1,min(max(1,fdim(params%box_crop)-1), &
                    &int(real(max(1,params%box_crop-1))*params%smpd_crop/params%lp)))
            endif
            call flush(logfhandle)
        end associate
    end subroutine prepare

    ! The basis and the raw embedding: from the cache (resume) or from the paired fit with its
    ! merge and the full-set fit; then one all-N embedding, cached and read
    ! out; then the component reliability and the latent deconvolution.
    subroutine obtain_embedding( self, params, build, rounds )
        ! The devices borrow the pass's budget and traffic through release below.
        class(flex_pca_application), target, intent(inout) :: self
        class(flex_pca_rounds),              intent(inout) :: rounds
        type(parameters),                    intent(inout) :: params
        type(builder),                       intent(inout) :: build
        associate( sess => self%sess )
            if( sess%l_resume )then
                ! the basis and embedding dominate runtime and do not depend on the state stage, so
                ! infile= re-runs only that stage
                call self%resume_from_cache(params)
                call self%bench%lap('resume embedding')
            else
                call estimate_covariance_mean(params, build, self%plane_store, sess%model%mean_vol, &
                    &sess%sel%pinds, sess%sel%nptcls, rounds=rounds)
                call self%bench%lap('mean')
                ! two disjoint mod-4-half fits advanced by one shared loop, merged, axis-weighted
                ! and refit over the full set (combine-then-refit: no restart, frozen rank and axes). The
                ! full-selection mean built above is not consumed: each fit scales its own.
                if( rounds%distributed() )then
                    write(logfhandle,'(A,I0,A)') '>>> FLEX_PCA PAIRED DISTRIBUTED: ', &
                        &rounds%nparts(), ' parts, one part per worker per iteration'
                    call flush(logfhandle)
                endif
                if( .not.rounds%distributed() .or. rounds%solve_on_gpu )then
                    if( .not. allocated(self%gpu) ) allocate(flex_gpu_pass :: self%gpu)
                    if( rounds%distributed() )then
                        call self%gpu%new_master(params%mlx)
                    else
                        call self%gpu%new(params%mlx)
                    endif
                endif
                call run_flex_pca_paired(params, build, self%plane_store, self%rec_env, sess%sel, sess%col_sep, &
                    &sess%neigs_req, sess%model, rounds, self%bench, pass=self%gpu)
                sess%l_paired_states = .true.
                call sess%clamp_state_axis
                if( rounds%distributed() .and. allocated(self%gpu) ) call self%gpu%release
                call self%embed_all(params, build, rounds)
                if( .not.rounds%distributed() .and. allocated(self%gpu) ) call self%gpu%release
                rounds%sizes%fit(1)%area = self%plane_store%window_area()
                ! nothing after the embedding reads planes: free the resident ones, delete the disk cache
                call self%plane_store%release
                call self%bench%lap('raw cache and readouts')
            endif
            ! resuming skips the split-half solve: fall back to the spread-over-posterior-variance proxy
            if( .not. allocated(sess%latent%comp_rho) )then
                allocate(sess%latent%comp_rho(sess%model%ncomp))
                call component_reliability_proxy(sess%latent%z, sess%latent%precision, sess%sel%nptcls, sess%model%ncomp, sess%latent%comp_rho)
                write(logfhandle,'(A)') '>>> FLEX_PCA resumed embedding: component reliability from the &
                    &spread/posterior-variance proxy (no cached split-half rho)'
            endif
            ! Latent deconvolution. Must stay after the cache write: the cache stores raw z, so a
            ! resume never deconvolves twice.
            call apply_latent_deconvolution(sess%latent, sess%model, sess%sel, &
                &sess%l_deconv_applied, sess%deconv_labels, sess%l_resume, sess%l_deconv_adopted, &
                &infile_path(params, sess%l_resume), sess%deconv_resp)
            call self%bench%lap('reliability and deconvolution')
            if( sess%l_deconv_applied )then
                ! a resume that adopted the cache already has the readouts from the original run
                if( .not. sess%l_deconv_adopted )then
                    if( allocated(sess%deconv_labels) )then
                        call deliver_latent_readouts(sess%readout, sess%sel, sess%model, sess%latent, params%l_umap, tag='_deconv', labels=sess%deconv_labels)
                    else
                        call deliver_latent_readouts(sess%readout, sess%sel, sess%model, sess%latent, params%l_umap, tag='_deconv')
                    endif
                endif
            endif
        end associate
    end subroutine obtain_embedding

    ! Resume: the raw embedding, its basis and statistics from the cache a previous run wrote.
    subroutine resume_from_cache( self, params )
        class(flex_pca_application), intent(inout) :: self
        type(parameters),            intent(inout) :: params
        integer :: q
        associate( sess => self%sess )
            call read_embedding_cache(params%infile%to_char(), params%box_crop, params%smpd_crop, sess%sel, sess%model, sess%latent)
            allocate(sess%latent%prior_precision(sess%model%ncomp))
            do q = 1, sess%model%ncomp
                sess%latent%prior_precision(q) = 1.d0 / max(sess%model%eigvals(q), DTINY)
            end do
            call sess%clamp_state_axis
            write(logfhandle,'(A,A)') '>>> FLEX_PCA RESUMED from embedding cache ',params%infile%to_char()
            write(logfhandle,'(A,I0,A,I0)') '>>> FLEX_PCA cached particles=',sess%sel%nptcls,' components=',sess%model%ncomp
            call flush(logfhandle)
        end associate
    end subroutine resume_from_cache

    ! One all-N embedding against the session's basis: the prior precision, the MAP solve with
    ! per-particle contrast (a qsys round when distributed and the basis is on disk under the plain
    ! namespace; in-process after the paired merge, whose full-set basis the embed workers do not
    ! load), the cache and the raw readouts.
    subroutine embed_all( self, params, build, rounds )
        class(flex_pca_application), intent(inout) :: self
        class(flex_pca_rounds),      intent(inout) :: rounds
        type(parameters),            intent(inout) :: params
        type(builder),               intent(inout) :: build
        integer :: q
        associate( sess => self%sess )
            if( allocated(sess%latent%prior_precision) ) deallocate(sess%latent%prior_precision)
            allocate(sess%latent%prior_precision(sess%model%ncomp))
            do q = 1, sess%model%ncomp
                sess%latent%prior_precision(q) = 1.d0 / max(sess%model%eigvals(q), DTINY)
            end do
            if( sess%l_paired_states )then
                if( rounds%distributed() ) call self%gather_planes(params, build, rounds)
                write(logfhandle,'(A,I0,A,I0,A)') '>>> FLEX_PCA MERGED EMBED: all-N pass over ', &
                    &sess%sel%nptcls,' selected particles (both halves) against the ',sess%model%ncomp, &
                    &'-component merged basis'
                write(logfhandle,'(A)') '>>> FLEX_PCA MERGED EMBED: plain prior; axis reliability is &
                    &the merge match cosine already in eigvals (split-half rho not applied)'
                call flush(logfhandle)
                call embed_latents_with_contrast(params, build, self%plane_store, sess%model, &
                    &sess%sel, sess%latent, rounds, l_zhalf=.true.)
            else
                write(logfhandle,'(A,ES12.4,A,ES12.4)') '>>> FLEX_PCA covariance eigenvalues: max=', &
                    &maxval(sess%model%eigvals),' min=',minval(sess%model%eigvals)
                call flush(logfhandle)
                ! one qsys round: the basis is fixed. Workers cannot finish -- the reliability prior
                ! couples every particle -- so they ship sufficient statistics and the master owns rho
                ! and the re-solve.
                if( rounds%distributed() )then
                    call save_probe_state(sess%model%ncomp, sess%model%eigvals, sess%model%sig2_eff)
                    call rounds%run_stage(params, flex_stage_request(stage=PCA_STAGE_EMBED, label='embedding'))
                    call embed_latents_with_contrast(params, build, self%plane_store, sess%model, &
                        &sess%sel, sess%latent, rounds, from_parts=.true., l_zhalf=.true.)
                else
                    call embed_latents_with_contrast(params, build, self%plane_store, sess%model, &
                        &sess%sel, sess%latent, rounds, l_zhalf=.true.)
                endif
            endif
            call self%bench%lap('contrast embedding')
            write(logfhandle,'(A,F7.3,A,F7.3)') '>>> FLEX_PCA per-particle contrast: mean=', &
                &real(sum(sess%latent%contrast)/real(sess%sel%nptcls,dp)),' sd=', &
                &real(sqrt(max(sum((sess%latent%contrast-sum(sess%latent%contrast)/sess%sel%nptcls)**2)/real(sess%sel%nptcls,dp),DTINY)))
            call flush(logfhandle)
            ! z is left in the physical units the MAP solve returns; the kernel metric does the weighting
            if( .not. sess%l_paired_states ) call write_covariance_eigenvolumes(sess%model%eigvals, sess%model%ncomp)
            call write_embedding_cache('flex_pca_embedding.bin', params%box_crop, params%smpd_crop, sess%sel, sess%model, sess%latent)
            ! raw readouts (the cache holds raw z); the deconvolved coordinates are what the run
            ! delivers and what the state stage re-derives on resume
            call deliver_latent_readouts(sess%readout, sess%sel, sess%model, sess%latent, params%l_umap)
            if( sess%l_paired_states )then
                write(logfhandle,'(A,I0,A)') '>>> FLEX_PCA PAIRED MERGE delivered; continuing into &
                    &the state stage with the ', sess%model%ncomp, '-component merged basis'
                call flush(logfhandle)
            endif
        end associate
    end subroutine embed_all

    ! The planes the parts left as files, for the master's embedding; the files are deleted. A part without one, or
    ! with planes of another preparation, has its particles prepared again
    subroutine gather_planes( self, params, build, rounds )
        class(flex_pca_application), intent(inout) :: self
        class(flex_pca_rounds),      intent(in)    :: rounds
        type(parameters),            intent(in)    :: params
        type(builder),               intent(in)    :: build
        type(string) :: fname
        integer      :: ipart, nread
        logical      :: ok
        call self%plane_store%enable(build%spproj_field%get_noris(), self%sess%sel%pinds, &
            &plane_preparation_key(params, build), held_planes_room(self))
        nread = 0
        do ipart = 1, rounds%nparts()
            fname = rounds%part_fname(PLANES_PART, ipart, params%numlen)
            call self%plane_store%read_part(fname, ok)
            if( ok ) nread = nread + 1
        end do
        call fname%kill
        write(logfhandle,'(A,I0,A,I0,A)') '>>> FLEX_PCA HELD PLANES: read from ', nread, ' of ', rounds%nparts(), ' parts'
        call flush(logfhandle)
        call drop_plane_parts(params, rounds)
    end subroutine gather_planes

    subroutine drop_plane_parts( params, rounds )
        class(parameters),      intent(in) :: params
        class(flex_pca_rounds), intent(in) :: rounds
        type(string) :: fname
        integer      :: ipart
        do ipart = 1, rounds%nparts()
            fname = rounds%part_fname(PLANES_PART, ipart, params%numlen)
            if( file_exists(fname) ) call del_file(fname)
        end do
        call fname%kill
    end subroutine drop_plane_parts

    ! the bytes this process may hold prepared planes in: what it was given, or a share of the node's available memory
    integer(int64) function held_planes_room( self )
        class(flex_pca_application), intent(in) :: self
        held_planes_room = self%planes_room
        if( held_planes_room < 0_int64 ) &
            &held_planes_room = max(0_int64, int(get_node_mem_available_bytes(), int64)) / PLANES_ROOM_DENOM
    end function held_planes_room

    ! State placement on the (deconvolved) embedding, the occupancy floor and the reconstruction band
    subroutine infer_states( self, params, build, cline )
        class(flex_pca_application), intent(inout) :: self
        type(parameters),            intent(inout) :: params
        type(builder),               intent(inout) :: build
        class(cmdline),              intent(inout) :: cline
        associate( sess => self%sess )
            ! the deconvolution's mixture components are the macro-clusters (full covariances,
            ! per-particle noise, held-out K); GMM AUTO's tied-covariance discovery only runs
            ! when no deconvolution happened
            if( params%min_state_frac > 0. )then
                ! population floor: exactly nstates hard-labelled states, every one at or above the floor
                ! (refine3D_states flex initialization relies on it)
                sess%l_pop_floor = .true.
                call place_states_with_population_floor(sess%latent, sess%model, sess%nkern, sess%state_axis, sess%min_neff, &
                    &params%min_state_frac, sess%states)
            else
                call build_covariance_state_weights(sess%latent, sess%nkern, sess%state_axis, sess%min_neff, sess%states, &
                    &macro_in=sess%deconv_labels, macro_resp=sess%deconv_resp)
            endif
            ! Drop states below min_neff before reconstruction (they gave artefact maps). The population
            ! floor has its own occupancy rule (min_state_frac): there a state is pruned only below the
            ! smaller of the two floors, so the absolute min_neff cannot drop a state that met the floor
            if( sess%l_pop_floor )then
                call prune_underpopulated_states(min(sess%min_neff, &
                    &max(1, nint(params%min_state_frac * real(sess%sel%nptcls)))), sess%states)
            else
                call prune_underpopulated_states(sess%min_neff, sess%states)
            endif
            ! rec_states=no: deliver the placement, labels and readouts without reconstructing any
            ! map -- the states stage is then seconds instead of minutes
            sess%l_state_rec = trim(params%rec_states) /= 'no'
            if( .not. sess%l_state_rec )then
                write(logfhandle,'(A)') '>>> FLEX_PCA STATE RECONSTRUCTION OFF (rec_states=no): labels and &
                    &tables only, no maps'
                call flush(logfhandle)
            endif
        end associate
    end subroutine infer_states

    ! Tables, the state weight set and hard labels into the project, the delivered state maps from
    ! the published set, and the manifest
    subroutine publish( self, params, build, rounds )
        class(flex_pca_application), intent(inout) :: self
        class(flex_pca_rounds),      intent(inout) :: rounds
        type(parameters),            intent(inout) :: params
        type(builder),               intent(inout) :: build
        associate( sess => self%sess )
            call write_covariance_tables(sess%readout, build, sess%sel, sess%model, sess%latent, sess%states)
            ! The delivered weight table as the project's state weight set, then the hard labels into
            ! the project itself, so the assignment can be judged by an INDEPENDENT reconstructor. Every
            ! non-worker delivers (shared memory, nparts=1 and the distributed master alike); a worker
            ! shares the master's projfile and must not write it.
            if( .not. rounds%is_worker() )then
                call write_state_weight_set(params, build, sess%sel%pinds, sess%states%weights, sess%states%labels)
                call register_embedding_artifact(params, build, 'flex_pca_embedding.bin')
                call write_discrete_state_project(build%spproj, sess%sel%pinds, sess%states%labels, sess%states%nstates, params%projfile)
                call self%bench%lap('tables and project')
                if( sess%l_state_rec )then
                    call deliver_state_maps(params, build, sess%states%nstates, rounds, self%plan_delivery)
                    call self%bench%lap('state map delivery')
                endif
            endif
            call write_covariance_manifest(params, sess%sel%nptcls, sess%model%ncomp, sess%states%nstates, sess%state_axis, sess%min_neff, sess%sigma_loaded)
        end associate
    end subroutine publish

    ! The distributed worker's one entry: the shared preparation (its particle list, poses, the
    ! pinned sigma decision), then exactly one stage body. Round state (stage, which_iter,
    ! maxits, nfits, pcafit) arrives in params from the master's job_descr. The caller (the
    ! worker strategy) signals completion with qsys_declare_part_finished.
    subroutine execute_worker_stage( self, params, build, cline, rounds )
        class(flex_pca_application), intent(inout) :: self
        class(flex_pca_rounds),      intent(inout) :: rounds
        type(parameters),            intent(inout) :: params
        type(builder),               intent(inout) :: build
        class(cmdline),              intent(inout) :: cline
        type(flex_fit_model) :: model
        type(flex_selection) :: sel
        type(string)         :: planes_fname
        logical              :: sigma_loaded, planes_read
        if( .not. allocated(self%plane_store) ) allocate(self%plane_store)
        call validate_covariance_inputs(params, cline%defined('vol1'), cline%defined('pindfile'), &
            &build, sel%pinds, sel%nptcls, rounds=rounds)
        call load_and_validate_sigma(params, build, cline, sigma_loaded, rounds=rounds)
        select case(params%stage)
            case(PCA_STAGE_PROBE, PCA_STAGE_FULLSET, PCA_STAGE_EMBED)
                call self%plane_store%adopt_cache(params, build, sel%pinds, sel%nptcls)
                ! the planes this part prepared in an earlier round of the run
                call self%plane_store%enable(build%spproj_field%get_noris(), sel%pinds, plane_preparation_key(params, build), &
                    &held_planes_room(self))
                planes_fname = rounds%part_fname(PLANES_PART, params%part, params%numlen)
                call self%plane_store%read_part(planes_fname, planes_read)
                ! the mean's scale comes from the master's cache
                call estimate_covariance_mean(params, build, self%plane_store, model%mean_vol, &
                    &sel%pinds, sel%nptcls, rounds=rounds)
                if( params%stage == PCA_STAGE_EMBED )then
                    call embed_worker_pass(params, build, self%plane_store, model, sel, rounds=rounds)
                else
                    if( .not. allocated(self%rec_env) ) allocate(self%rec_env)
                    call self%rec_env%new(params%mskfile, params%box, params%smpd, &
                        &params%mskdiam, params%box_crop, params%smpd_crop)
                    if( rounds%gpu_shares > 0 )then
                        allocate(flex_gpu_pass :: self%gpu)
                        call self%gpu%new_worker(rounds%gpu_shares,rounds%cache_cap,rounds%device_cap)
                        rounds%sizes%gpu_worker = .true.
                    endif
                    call probe_worker_pass(params, build, self%plane_store, self%rec_env, model, sel, rounds, pass=self%gpu)
                    if( allocated(self%gpu) ) call self%gpu%release
                endif
                if( .not. planes_read .and. self%plane_store%is_complete() ) &
                    &call self%plane_store%write_part(planes_fname)
                call planes_fname%kill
                call model%mean_vol%kill
            case default
                THROW_HARD('unknown flex_pca worker stage')
        end select
        deallocate(sel%pinds)
        call self%kill
    end subroutine execute_worker_stage

end module simple_flex_pca_application
