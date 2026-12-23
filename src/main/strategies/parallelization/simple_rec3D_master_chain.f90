!@descr: the PCG master's trailing chain: a state's pair held or on disk, its blend weights, its halves and manifest
submodule (simple_rec3D_master) simple_rec3D_master_chain
use simple_defs,                 only: logfhandle
use simple_oris,                 only: population_blend_weights
use simple_reconstructor,        only: rec_raw_accum_compatible
use simple_refine3D_fnames,      only: refine3D_rec_trail_accum_fname, refine3D_rec_trail_manifest_fname
use simple_refine3D_provenance,  only: provenance_stamp, publish_reuse_provenance, stamp_reuse_provenance
use simple_string_utils,         only: fmt_dec, log_item
use simple_syslib,               only: del_file, file_exists
use simple_timer,                only: tic, toc
use simple_trail_chain_manifest, only: trail_chain_manifest, TRAIL_MANIFEST_OK
implicit none
#include "simple_local_flags.inc"

contains

    ! the state's chain pair, held by the run's store (dropped there when it no longer matches) or on disk, where
    ! a pair of another identity is discarded; chain_gen_prev becomes the held pair's generation
    module subroutine find_chain_pair( self, state_here, l_even_here, l_odd_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        logical,                     intent(out)   :: l_even_here, l_odd_here
        type(string) :: fname
        self%l_chain_in_store = .false.
        if( self%l_store )then
            if( self%trail_store%holds(state_here) )then
                if( self%trail_store%compatible(state_here, self%params%box_crop, self%params%smpd_crop, self%chain_provenance, self%wset_id, &
                    &self%params%nstates) )then
                    self%l_chain_in_store = .true.
                    self%chain_gen_prev   = self%trail_store%get_gen(state_here)
                else
                    call self%trail_store%drop(state_here)
                    write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(state_here)//&
                        &', stale trailing chain discarded (geometry or identity change); re-seeding from the current sample')
                endif
            endif
        endif
        if( self%l_chain_in_store )then
            l_even_here = .true.
            l_odd_here  = .true.
            return
        endif
        call self%discard_stale_trail_chain_pair(state_here)
        fname       = refine3D_rec_trail_accum_fname(state_here, 'even')
        l_even_here = file_exists(fname)
        fname       = refine3D_rec_trail_accum_fname(state_here, 'odd')
        l_odd_here  = file_exists(fname)
        call fname%kill
    end subroutine find_chain_pair

    ! Population-rule weights of one state's chain pair. The chain's represented
    ! population M(s) is read from the pair's manifest (a mass under a state
    ! weight set); with N(s) active
    ! updated rows and n(s) in the current sample, current *= s = u/f and
    ! chain *= w = (1-u)*N/M, so the blended mass is N whatever joined or left
    ! the state, and the current-map coefficient stays u. With N = M this is
    ! the former chain weight 1 - u.
    module subroutine set_chain_blend_weights( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        type(trail_chain_manifest) :: man
        type(string)               :: manifest
        real                       :: mnew, mrep
        integer                    :: status, nnew
        ! M: the mass the chain pair represents, held with the pair or read from its manifest (validated by
        ! discard_stale_trail_chain_pair)
        if( self%l_chain_in_store )then
            mrep = self%trail_store%get_mrep(state_here)
        else
            manifest = refine3D_rec_trail_manifest_fname(state_here)
            call man%read(manifest, status)
            if( status /= TRAIL_MANIFEST_OK ) THROW_HARD('unreadable PCG trailing chain manifest')
            mrep = man%get_mrep()
            call man%kill
            call manifest%kill
        endif
        call population_blend_weights(self%rnrep(state_here), self%rnsmp(state_here), mrep, &
            &self%current_scales(state_here), self%chain_weights(state_here), mnew, ufrac=self%update_weights(state_here))
        nnew = self%count_first_time(state_here)
        write(logfhandle,'(A)') log_item('PCG TRAIL BLEND', 'state '//int2str(state_here)//', '//&
            &fmt_dec(self%rnsmp(state_here), 0)//' of '//fmt_dec(self%rnrep(state_here), 0)//' sampled (U '//&
            &fmt_dec(self%update_weights(state_here), 4)//', '//int2str(nnew)//' first-time), chain mass '//&
            &fmt_dec(mrep, 0)//' weight '//fmt_dec(self%chain_weights(state_here), 4)//', current scale '//&
            &fmt_dec(self%current_scales(state_here), 4))
    end subroutine set_chain_blend_weights

    ! first-time rows (updatecnt = 1) of the current sample of a state
    module function count_first_time( self, state_here ) result( nnew )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        integer :: nnew
        integer :: p, sample_ind
        sample_ind = 0
        do p = 1, self%build%spproj_field%get_noris()
            sample_ind = max(sample_ind, self%build%spproj_field%get_sampled(p))
        enddo
        nnew = 0
        do p = 1, self%build%spproj_field%get_noris()
            if( self%build%spproj_field%get_state(p) /= state_here ) cycle
            if( self%build%spproj_field%get_sampled(p) /= sample_ind ) cycle
            if( self%build%spproj_field%get_updatecnt(p) == 1 ) nnew = nnew + 1
        enddo
    end function count_first_time

    ! Discard a chain pair of another identity: provenance, field of view, a
    ! larger crop than the current, or an unreadable or old format; constant-
    ! FOV crop growth is not stale (zero-extension on read). Both halves go
    ! together; the caller re-seeds the chain from the current sample.
    module subroutine discard_stale_trail_chain_pair( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        type(string) :: even_fname, odd_fname
        logical      :: l_even_here, l_odd_here, l_stale
        even_fname  = refine3D_rec_trail_accum_fname(state_here, 'even')
        odd_fname   = refine3D_rec_trail_accum_fname(state_here, 'odd')
        l_even_here = file_exists(even_fname)
        l_odd_here  = file_exists(odd_fname)
        l_stale     = .false.
        if( l_even_here ) l_stale = .not. rec_raw_accum_compatible(even_fname, &
            &self%params%box_crop, self%params%smpd_crop, self%chain_provenance)
        if( .not. l_stale .and. l_odd_here ) l_stale = .not. rec_raw_accum_compatible(odd_fname, &
            &self%params%box_crop, self%params%smpd_crop, self%chain_provenance)
        ! the manifest publishes the pair: missing, unreadable, of another weight set or of other sizes = stale
        if( .not. l_stale .and. (l_even_here .or. l_odd_here) ) l_stale = .not. self%chain_manifest_valid(state_here)
        if( l_stale )then
            if( l_even_here ) call del_file(even_fname)
            if( l_odd_here  ) call del_file(odd_fname)
            even_fname = refine3D_rec_trail_manifest_fname(state_here)
            call del_file(even_fname)
            write(logfhandle,'(A)') log_item('PCG', 'state '//int2str(state_here)//&
                &', stale trailing chain discarded (geometry or identity change); re-seeding from the current sample')
        endif
        call even_fname%kill
        call odd_fname%kill
    end subroutine discard_stale_trail_chain_pair

    ! contributors of the full population of a state half (the rows a chain represents)
    module function count_full_state_half( self, state_here, eo_here ) result(n)
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here, eo_here
        integer  :: n
        real(dp) :: mass
        call self%full_state_half(state_here, eo_here, n, mass)
    end function count_full_state_half

    ! contributors and applied mass of the full population of a state half: the rows of the half with
    ! the state (label, or a member of the weight set), updated once any row was updated
    module subroutine full_state_half( self, state_here, eo_here, n, mass )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here, eo_here
        integer,                     intent(out)   :: n
        real(dp),                    intent(out)   :: mass
        integer, allocatable :: rows(:), members(:)
        real,    allocatable :: wmem(:)
        logical, allocatable :: l_row(:)
        integer :: p
        n    = 0
        mass = 0.0_dp
        if( self%l_weighted )then
            allocate(l_row(self%params%fromp:self%params%top), source=.false.)
            do p = self%params%fromp, self%params%top
                if( self%build%spproj_field%get_state(p) <= 0 ) cycle
                if( self%l_has_updates .and. self%build%spproj_field%get_updatecnt(p) < 1 ) cycle
                if( self%build%spproj_field%get_half(p) /= eo_here ) cycle
                l_row(p) = .true.
            enddo
            rows = pack([(p, p = self%params%fromp, self%params%top)], l_row)
            call self%wset%get_members(state_here, rows, members, wmem)
            n    = size(members)
            mass = sum(real(wmem,dp))
            deallocate(rows, members, wmem, l_row)
            return
        endif
        do p = self%params%fromp, self%params%top
            if( self%build%spproj_field%get_state(p) /= state_here ) cycle
            if( self%l_has_updates .and. self%build%spproj_field%get_updatecnt(p) < 1 ) cycle
            if( self%build%spproj_field%get_half(p) /= eo_here ) cycle
            n = n + 1
        enddo
        mass = real(n, dp)
    end subroutine full_state_half

    ! write one half of the chain pair at the full population's contributors and mass; the first half
    ! deletes the pair's manifest so an interrupted write never validates
    module subroutine write_chain_half( self, recop, fname, state_here, eo_here )
        class(rec3D_master), target, intent(inout) :: self
        class(reconstructor),        intent(inout) :: recop
        class(string),               intent(in)    :: fname
        integer,                     intent(in)    :: state_here, eo_here
        type(string) :: manifest
        integer      :: n
        real(dp)     :: mass
        if( .not. any(self%chain_written) )then
            manifest = refine3D_rec_trail_manifest_fname(state_here)
            call del_file(manifest)
            call manifest%kill
        endif
        call self%full_state_half(state_here, eo_here, n, mass)
        if( self%l_store )then
            call self%trail_store%put_half(state_here, eo_here, recop, n, mass, self%wset_id, self%chain_provenance)
        else
            call recop%write_raw_accum(fname, state_here, eo_here, 1, 1, n, self%chain_provenance, mass=mass, wset_id=self%wset_id)
        endif
        self%chain_written(eo_here+1) = .true.
        self%chain_contrib(eo_here+1) = n
        self%chain_mass(eo_here+1)    = mass
    end subroutine write_chain_half

    ! publish the chain pair of a state: represented mass, contributors, identity and component sizes
    module subroutine write_chain_manifest( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        type(trail_chain_manifest) :: man
        type(provenance_stamp)     :: stamp
        type(string)               :: manifest, half_fname, files(3)
        integer(int64)             :: sizes(4)
        integer                    :: io_stat, gen
        integer(timer_int_kind)    :: t_manifest
        if( L_BENCH_GLOB ) t_manifest = tic()
        if( self%l_store )then
            ! the run's end writes the pair, this manifest and this record from the store
            call stamp_reuse_provenance(self%params, self%build%spproj, self%build%spproj_field, 'chain', stamp)
            call self%trail_store%publish(state_here, self%chain_gen_prev + 1, self%params%box_crop, self%params%smpd_crop, &
                &self%build%spproj_field%get_noris(), self%params%nstates, real(sum(self%chain_mass)), sum(self%chain_contrib), self%wset_id, &
                &stamp)
            call stamp%kill
            if( L_BENCH_GLOB ) self%bt%rt_chain = self%bt%rt_chain + toc(t_manifest)
            return
        endif
        sizes = 0_int64
        half_fname = refine3D_rec_trail_accum_fname(state_here, 'even')
        inquire(file=half_fname%to_char(), size=sizes(1))
        half_fname = refine3D_rec_trail_accum_fname(state_here, 'odd')
        inquire(file=half_fname%to_char(), size=sizes(2))
        call half_fname%kill
        manifest = refine3D_rec_trail_manifest_fname(state_here)
        gen = self%chain_gen_prev + 1
        call man%new(self%params%box_crop, self%params%smpd_crop, self%build%spproj_field%get_noris(), self%params%nstates, state_here, &
            &gen, sizes, real(sum(self%chain_mass)), sum(self%chain_contrib), self%wset_id)
        call man%write(manifest, io_stat)
        if( io_stat /= 0 ) THROW_WARN('failed to write the PCG trailing chain manifest; the chain will be re-seeded')
        if( io_stat == 0 )then
            files(1) = manifest
            files(2) = refine3D_rec_trail_accum_fname(state_here, 'even')
            files(3) = refine3D_rec_trail_accum_fname(state_here, 'odd')
            call publish_reuse_provenance(self%params, self%build%spproj, self%build%spproj_field, 'chain', manifest, files)
        endif
        call man%kill
        call manifest%kill
        if( L_BENCH_GLOB ) self%bt%rt_chain = self%bt%rt_chain + toc(t_manifest)
    end subroutine write_chain_manifest

    ! the pair's manifest exists, parses, belongs to this weight set and state layout, and matches both sizes
    module function chain_manifest_valid( self, state_here ) result( l_valid )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        logical                    :: l_valid
        type(trail_chain_manifest) :: man
        type(string)               :: manifest, half_fname
        integer(int64)             :: sz_even, sz_odd
        integer                    :: status
        l_valid  = .false.
        manifest = refine3D_rec_trail_manifest_fname(state_here)
        call man%read(manifest, status)
        call manifest%kill
        if( status /= TRAIL_MANIFEST_OK ) return
        sz_even = -1_int64
        sz_odd  = -1_int64
        half_fname = refine3D_rec_trail_accum_fname(state_here, 'even')
        if( file_exists(half_fname) ) inquire(file=half_fname%to_char(), size=sz_even)
        half_fname = refine3D_rec_trail_accum_fname(state_here, 'odd')
        if( file_exists(half_fname) ) inquire(file=half_fname%to_char(), size=sz_odd)
        call half_fname%kill
        l_valid = all(man%get_wset_id() == self%wset_id) .and. man%get_state() == state_here .and. &
            &man%get_nstates() == self%params%nstates .and. man%get_size(1) == sz_even .and. man%get_size(2) == sz_odd
        ! a blended chain continues the generation count of the chain it replaces; a re-seed restarts at one
        if( l_valid ) self%chain_gen_prev = man%get_gen()
        call man%kill
    end function chain_manifest_valid

end submodule simple_rec3D_master_chain
