!@descr: the PCG master's atomicity prior: the model beside pdbfile, the prior on a pair's operators, its products
submodule (simple_rec3D_master) simple_rec3D_master_atomic
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use simple_atoms,                  only: atoms
use simple_defs,                   only: logfhandle, LONGSTRLEN
use simple_defs_fname,             only: MRC_EXT
use simple_fileio,                 only: add2fbody, fileiochk, fopen, get_fbody
use simple_rec_atomic_prior,       only: rec_atomic_prior_stats
use simple_refine3D_fnames,        only: refine3D_state_halfvol_fname, refine3D_state_vol_fname
use simple_string_utils,           only: fmt_dec, fmt_sci, log_item, real2str
use simple_syslib,                 only: file_exists
implicit none
#include "simple_local_flags.inc"

contains

    ! atm_prior=yes, between the prior-free base solve and its re-solve: the model of pdbfile on the solve support,
    ! its kernel width fitted on the merged base map (or bfac_data), the strength from the base pair's moments (or
    ! lambda_atm), amplitudes fitted per half through that half's operator, then the prior on both operators
    module subroutine prepare_atomic_prior_on_pair( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        real, allocatable :: pos(:,:), supp(:,:,:), xb(:,:,:), model_map(:,:,:)
        real, allocatable :: atom_bfac(:), atom_occ(:), atom_prior_intensity(:), t_shells(:)
        type(atoms)                  :: model
        type(rec_atomic_prior_stats) :: astats
        real                         :: bdata, lambda_rel_est, shift_a, t_ds
        integer                      :: i, nsh
        logical                      :: l_widths, l_fitted_model
        call model%new(self%params%pdbfile)
        if( model%get_n() < 1 ) THROW_HARD('the atom model pdbfile holds no atoms; atm_prior')
        ! PDB A = 0-based native voxel * smpd; the crop keeps the box centre and the field of view
        shift_a = real(self%params%box/2) * self%params%smpd
        allocate(pos(3,model%get_n()))
        do i = 1, model%get_n()
            pos(:,i) = (model%get_coord(i) - shift_a) / self%params%smpd_crop + real(self%params%box_crop/2 + 1)
        end do
        call self%read_species_prior_fields(model%get_n(), atom_bfac, atom_occ, atom_prior_intensity, l_widths, l_fitted_model)
        if( l_widths ) call self%read_model_transfer(t_ds, t_shells)
        call model%kill
        call self%even_job%recop%get_solve_support(supp)
        if( l_fitted_model )then
            call self%atm_prior%new(self%params%box_crop, self%params%smpd_crop, pos, supp, bfacs=atom_bfac, t_ds=t_ds,&
                &t_shells=t_shells, occupancies=atom_occ, intensities=atom_prior_intensity)
        elseif( l_widths )then
            call self%atm_prior%new(self%params%box_crop, self%params%smpd_crop, pos, supp, bfacs=atom_bfac, t_ds=t_ds,&
                &t_shells=t_shells)
        else
            call self%atm_prior%new(self%params%box_crop, self%params%smpd_crop, pos, supp)
        endif
        deallocate(pos, supp)
        xb  = 0.5 * (self%even_job%x + self%odd_job%x)
        nsh = 0
        if( l_widths )then
            bdata = 0.
        elseif( self%params%l_bfac_data_fit )then
            call self%atm_prior%fit_width(xb, bdata, nsh)
        else
            bdata = self%params%bfac_data
        endif
        if( .not. l_widths )then
            if( bdata > 0. ) call self%atm_prior%build(self%atm_prior%get_bfac_min() + bdata)
        endif
        lambda_rel_est = self%atm_prior%estimate_lambda(xb, self%even_job%x, self%odd_job%x)
        self%atm_lambda_rel = lambda_rel_est
        if( self%params%lambda_atm > 0. ) self%atm_lambda_rel = self%params%lambda_atm
        astats = self%atm_prior%get_stats()
        write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'state '//int2str(state_here)//', '//&
            &int2str(astats%natoms)//' of '//int2str(astats%natoms_in)//' atoms ('//int2str(astats%ndup)//&
            &' duplicates, '//int2str(astats%noutside)//' off the support)')
        if( astats%fitted_model )then
            write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'fitted B min/mean/max '//&
                &fmt_dec(astats%bfac_model_min, 3)//' '//fmt_dec(astats%bfac_model_mean, 3)//' '//&
                &fmt_dec(astats%bfac_model_max, 3)//' A^2, mean occupancy '//fmt_dec(astats%occupancy_mean, 4)//&
                &', mean posterior intensity '//fmt_sci(astats%intensity_mean, 3))
        elseif( astats%atom_widths )then
            write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'per-atom B min/mean/max '//&
                &fmt_dec(astats%bfac_model_min, 3)//' '//fmt_dec(astats%bfac_model_mean, 3)//' '//&
                &fmt_dec(astats%bfac_model_max, 3)//' A^2 through the measured transfer (reach '//&
                &fmt_dec(astats%foot_reach, 2)//' A, footprint radius '//int2str(astats%foot_rad)//'), amplitudes free')
        else
            write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'B_min '//fmt_dec(astats%bfac_min, 3)//&
                &' A^2 + B_data '//fmt_dec(astats%bfac_data, 3)//' A^2 (fit over '//int2str(nsh)//&
                &' shells), sigma '//fmt_dec(astats%sigma_vox, 3)//' voxels, footprint radius '//&
                &int2str(astats%foot_rad))
        endif
        write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'N S E C^2 '//fmt_sci(astats%noise, 3)//' '//&
            &fmt_sci(astats%signal, 3)//' '//fmt_sci(astats%explained, 3)//' '//fmt_dec(astats%c2, 4)//&
            &' -> lambda_rel estimate '//fmt_dec(astats%lambda_rel_est, 5)//' (merged-map ratio '//&
            &fmt_dec(astats%lambda_rel_merged, 5)//')')
        ! amplitudes per half through its own operator, before the prior is attached (it vanishes on span(G))
        allocate(self%atm_c(self%atm_prior%get_natoms(),2), source=0._dp)
        call self%run_half_pair(fit_prior=self%atm_prior)
        if( self%atm_prior%uses_fitted_model() )then
            model_map = self%atm_prior%project(xb)
        else
            model_map = 0.5 * (self%even_job%recop%atomic_model_map(self%atm_prior, self%atm_c(:,1)) + &
                &self%odd_job%recop%atomic_model_map(self%atm_prior, self%atm_c(:,2)))
        endif
        call self%atm_res%new([self%params%box_crop,self%params%box_crop,self%params%box_crop], self%params%smpd_crop)
        call self%atm_res%set_rmat(xb - model_map, .false.)
        deallocate(xb, model_map)
        write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'free amplitudes fitted for diagnostics, even '//&
            &int2str(self%atm_amp_nits(1))//' iterations (residual '//fmt_sci(self%atm_amp_rres(1), 3)//'), odd '//&
            &int2str(self%atm_amp_nits(2))//' iterations (residual '//fmt_sci(self%atm_amp_rres(2), 3)//')')
        call self%even_job%recop%set_atomic_prior(self%atm_prior, self%atm_lambda_rel)
        call self%odd_job%recop%set_atomic_prior(self%atm_prior, self%atm_lambda_rel)
        self%atm_lambda_abs = [self%even_job%recop%get_atomic_lambda(), self%odd_job%recop%get_atomic_lambda()]
        write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'lambda_rel '//fmt_dec(self%atm_lambda_rel, 5)//&
            &', lambda_A even/odd '//fmt_sci(self%atm_lambda_abs(1), 3)//' '//fmt_sci(self%atm_lambda_abs(2), 3)//&
            &', realspace diagonal even/odd '//fmt_sci(self%even_job%recop%get_realspace_diagonal(), 3)//' '//&
            &fmt_sci(self%odd_job%recop%get_realspace_diagonal(), 3))
    end subroutine prepare_atomic_prior_on_pair

    ! The per-atom table beside the PDB carries the density model of detect_atoms: for
    ! <fbody>_ATMS.pdb it is <fbody>_atoms.csv, whose widths (BFAC) shape the kernels while the amplitudes stay
    ! free (the loop's prior); for <fbody>_species.pdb it is
    ! <fbody>_species.csv, whose species-posterior intensity (POSTERIOR_INTENSITY) with BFAC and OCCUPANCY fixes
    ! the fitted model up to one scale. Columns are found by name; a PDB without a table keeps the position-only
    ! prior at one width
    module subroutine read_species_prior_fields( self, natoms, bfacs, occupancies, prior_intensities, found_widths, found_model )
        class(rec3D_master), target,      intent(inout) :: self
        integer,                          intent(in)    :: natoms
        real,                allocatable, intent(out)   :: bfacs(:), occupancies(:), prior_intensities(:)
        logical,                          intent(out)   :: found_widths, found_model
        character(len=*), parameter   :: ATMS_TAG = '_ATMS'
        character(len=:), allocatable :: stem
        type(string)              :: csvfile, stem_str
        character(len=LONGSTRLEN) :: line
        integer                   :: funit, io_stat, i, ncol, col_b, col_int, col_occ, nzero, lstem
        found_widths = .false.
        found_model  = .false.
        stem_str = get_fbody(self%params%pdbfile, 'pdb')
        stem     = stem_str%to_char()
        lstem    = len(stem)
        csvfile = string(stem//'.csv')
        if( .not. file_exists(csvfile) )then
            if( lstem > len(ATMS_TAG) )then
                if( stem(lstem-len(ATMS_TAG)+1:) == ATMS_TAG ) csvfile = string(stem(:lstem-len(ATMS_TAG))//'_atoms.csv')
            endif
        endif
        if( .not. file_exists(csvfile) ) return
        call fopen(funit, file=csvfile, status='old', action='read', iostat=io_stat)
        call fileiochk('atomic prior opening fitted model table '//csvfile%to_char(), io_stat)
        read(funit,'(A)',iostat=io_stat) line
        call fileiochk('atomic prior reading fitted model table header', io_stat)
        ncol    = nfields(line)
        col_b   = column_of(line, 'BFAC')
        col_int = column_of(line, 'POSTERIOR_INTENSITY')
        col_occ = column_of(line, 'OCCUPANCY')
        if( col_b == 0 )then
            call fclose(funit)
            return
        endif
        allocate(bfacs(natoms), occupancies(natoms), prior_intensities(natoms), source=1.)
        nzero = 0
        do i = 1, natoms
            read(funit,'(A)',iostat=io_stat) line
            call fileiochk('atomic prior reading fitted model table row '//int2str(i)//' of '//csvfile%to_char(), io_stat)
            if( nfields(line) /= ncol ) THROW_HARD('fitted model table row '//int2str(i)//' has not the header''s columns; atomic prior')
            bfacs(i) = field_value(line, col_b)
            if( col_occ > 0 ) occupancies(i) = field_value(line, col_occ)
            if( col_int > 0 )then
                prior_intensities(i) = field_value(line, col_int)
                ! an atom fitted to zero intensity keeps its kernel at vanishing weight rather than stopping the solve
                if( .not. prior_intensities(i) > 0. )then
                    prior_intensities(i) = TINY
                    nzero = nzero + 1
                endif
            endif
        enddo
        read(funit,'(A)',iostat=io_stat) line
        if( io_stat == 0 ) THROW_HARD('fitted model table has more rows than its PDB; atomic prior')
        call fclose(funit)
        if( any(.not. ieee_is_finite(bfacs)) .or. any(.not. ieee_is_finite(occupancies)) .or. &
            &any(.not. ieee_is_finite(prior_intensities)) ) THROW_HARD('fitted atomic model fields must be finite')
        if( nzero > 0 ) write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', int2str(nzero)//&
            &' atoms of the table have zero fitted intensity')
        found_widths = .true.
        found_model  = col_int > 0
        if( found_model )then
            write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'fitted model read from '//csvfile%to_char())
        else
            write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'per-atom widths read from '//csvfile%to_char())
        endif
    end subroutine read_species_prior_fields

    ! the transfer the density model was fitted through: <fbody>_transfer.tsv beside <fbody>_ATMS.pdb or
    ! <fbody>_species.pdb
    module subroutine read_model_transfer( self, ds, t )
        use simple_nano_density, only: read_transfer_tsv
        class(rec3D_master), target,      intent(inout) :: self
        real,                             intent(out)   :: ds
        real,                allocatable, intent(out)   :: t(:)
        character(len=*), parameter   :: TAGS(2) = [character(len=8) :: '_ATMS', '_species']
        character(len=:), allocatable :: stem
        type(string) :: stem_str, tsvfile
        integer      :: it, lt
        stem_str = get_fbody(self%params%pdbfile, 'pdb')
        stem     = stem_str%to_char()
        do it = 1, size(TAGS)
            lt = len_trim(TAGS(it))
            if( len(stem) > lt )then
                if( stem(len(stem)-lt+1:) == trim(TAGS(it)) )then
                    stem = stem(:len(stem)-lt)
                    exit
                endif
            endif
        enddo
        tsvfile = string(stem//'_transfer.tsv')
        if( .not. file_exists(tsvfile) ) THROW_HARD('the transfer of the density model is missing beside pdbfile: '//tsvfile%to_char())
        call read_transfer_tsv(tsvfile, ds, t)
        write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'transfer read from '//tsvfile%to_char())
    end subroutine read_model_transfer

    integer function nfields( line )
        character(len=*), intent(in) :: line
        integer :: j
        nfields = 1
        do j = 1, len_trim(line)
            if( line(j:j) == ',' ) nfields = nfields + 1
        enddo
    end function nfields

    ! 1-based index of the comma-separated header field equal to name, 0 when absent
    integer function column_of( header, name )
        character(len=*), intent(in) :: header, name
        integer :: j, start, icol
        column_of = 0
        icol  = 1
        start = 1
        do j = 1, len_trim(header) + 1
            if( j > len_trim(header) .or. header(j:j) == ',' )then
                if( trim(adjustl(header(start:j-1))) == name )then
                    column_of = icol
                    return
                endif
                icol  = icol + 1
                start = j + 1
            endif
        enddo
    end function column_of

    ! the real value of comma-separated field icol of line
    real function field_value( line, icol )
        character(len=*), intent(in) :: line
        integer,          intent(in) :: icol
        integer :: j, start, jcol, io_stat
        field_value = 0.
        jcol  = 1
        start = 1
        do j = 1, len_trim(line) + 1
            if( j > len_trim(line) .or. line(j:j) == ',' )then
                if( jcol == icol )then
                    read(line(start:j-1),*,iostat=io_stat) field_value
                    call fileiochk('atomic prior parsing fitted model table field '//int2str(icol), io_stat)
                    return
                endif
                jcol  = jcol + 1
                start = j + 1
            endif
        enddo
        THROW_HARD('fitted model table field '//int2str(icol)//' is missing; atomic prior')
    end function field_value

    ! atm_prior=yes: the prior-free pair and its average under _base, the residual to the active atom model under _res, the
    ! sidecar _atmprior.txt; prior_free_even/prior_free_odd and merged still hold the base pair here
    module subroutine write_atomic_prior_products( self, state_here )
        class(rec3D_master), target, intent(inout) :: self
        integer,                     intent(in)    :: state_here
        type(rec_atomic_prior_stats) :: astats
        type(string)                 :: fname
        integer                      :: funit
        fname = add2fbody(refine3D_state_halfvol_fname(state_here, 'even'), MRC_EXT, '_base')
        call self%prior_free_even%write(fname, del_if_exists=.true.)
        fname = add2fbody(refine3D_state_halfvol_fname(state_here, 'odd'), MRC_EXT, '_base')
        call self%prior_free_odd%write(fname, del_if_exists=.true.)
        fname = add2fbody(refine3D_state_vol_fname(state_here), MRC_EXT, '_base')
        call self%merged%write(fname, del_if_exists=.true.)
        fname = add2fbody(refine3D_state_vol_fname(state_here), MRC_EXT, '_res')
        call self%atm_res%write(fname, del_if_exists=.true.)
        astats = self%atm_prior%get_stats()
        fname  = get_fbody(refine3D_state_vol_fname(state_here), 'mrc')//'_atmprior.txt'
        call fopen(funit, file=fname, status='replace', action='write')
        write(funit,'(A,A)')      'pdbfile=',            self%params%pdbfile%to_char()
        write(funit,'(A,I0)')     'natoms_in=',          astats%natoms_in
        write(funit,'(A,I0)')     'natoms=',             astats%natoms
        write(funit,'(A,I0)')     'natoms_duplicate=',   astats%ndup
        write(funit,'(A,I0)')     'natoms_off_support=', astats%noutside
        write(funit,'(A,I0)')     'support_voxels=',     astats%nsupport
        write(funit,'(A,F10.4)')  'bfac_min=',           astats%bfac_min
        write(funit,'(A,F10.4)')  'bfac_data=',          astats%bfac_data
        write(funit,'(A,L1)')     'bfac_data_fitted=',   self%params%l_bfac_data_fit .and. .not. astats%atom_widths
        write(funit,'(A,L1)')     'atom_widths=',        astats%atom_widths
        write(funit,'(A,L1)')     'fitted_model=',       astats%fitted_model
        write(funit,'(A,L1)')     'atom_transfer=',      astats%transfer
        write(funit,'(A,F10.4)')  'atom_reach=',         astats%foot_reach
        write(funit,'(A,F10.4)')  'bfac_model_min=',     astats%bfac_model_min
        write(funit,'(A,F10.4)')  'bfac_model_mean=',    astats%bfac_model_mean
        write(funit,'(A,F10.4)')  'bfac_model_max=',     astats%bfac_model_max
        write(funit,'(A,F10.6)')  'occupancy_mean=',     astats%occupancy_mean
        write(funit,'(A,ES14.6)') 'posterior_intensity_mean=', astats%intensity_mean
        write(funit,'(A,I0)')     'width_fit_shells=',   astats%nshells_fit
        write(funit,'(A,F10.4)')  'sigma_voxels=',       astats%sigma_vox
        write(funit,'(A,I0)')     'footprint_radius=',   astats%foot_rad
        write(funit,'(A,I0)')     'gram_nnz=',           astats%gram_nnz
        write(funit,'(A,ES14.6)') 'N=',                  astats%noise
        write(funit,'(A,ES14.6)') 'S=',                  astats%signal
        write(funit,'(A,ES14.6)') 'E=',                  astats%explained
        write(funit,'(A,F10.6)')  'C2=',                 astats%c2
        write(funit,'(A,F12.6)')  'lambda_rel_merged=',  astats%lambda_rel_merged
        write(funit,'(A,F12.6)')  'lambda_rel_estimate=', astats%lambda_rel_est
        write(funit,'(A,F12.6)')  'lambda_rel=',         self%atm_lambda_rel
        write(funit,'(A,L1)')     'lambda_rel_given=',   self%params%lambda_atm > 0.
        write(funit,'(A,2ES14.6)') 'lambda_A_even_odd=', self%atm_lambda_abs
        write(funit,'(A,2I6)')    'amplitude_its_even_odd=',   self%atm_amp_nits
        write(funit,'(A,2ES14.6)') 'amplitude_resid_even_odd=', self%atm_amp_rres
        write(funit,'(A,2I6)')    'solve_its_even_odd=',       self%atm_nits
        write(funit,'(A,2ES14.6)') 'solve_resid_l2_even_odd=',  self%atm_resid
        write(funit,'(A,2ES14.6)') 'solve_resid_m_even_odd=',   self%atm_mres
        write(funit,'(A,I0)')     'maxits_atm=',         self%params%maxits_atm
        write(funit,'(A,ES14.6)') 'rtol_atm=',           self%params%rtol_atm
        call fclose(funit)
        call fname%kill
        write(logfhandle,'(A)') log_item('PCG ATOMIC PRIOR', 'state '//int2str(state_here)//&
            &', prior-free pair written under _base (the FSC is theirs), residual to the active atom model '//&
            &'under _res, prior''d pair ships')
    end subroutine write_atomic_prior_products

    module function atomic_prior_provenance( self ) result( prov )
        class(rec3D_master), target, intent(inout) :: self
        character(len=:), allocatable :: prov
        prov = 'lambda_rel='//trim(real2str(self%atm_lambda_rel))//' natoms='//int2str(self%atm_prior%get_natoms())//&
            &' bfac='//trim(real2str(self%atm_prior%get_bfac()))//' fitted_model='//&
            &merge('yes','no ',self%atm_prior%uses_fitted_model())
    end function atomic_prior_provenance

end submodule simple_rec3D_master_atomic
