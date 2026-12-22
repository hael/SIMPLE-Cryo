!@descr: the dataset package of a 3D consensus: the selected particles as a relocatable project without 3D orientations, the consensus on its rows and its maps
module simple_ptcl_consensus_package
use simple_defs,                     only: logfhandle, CWD_GLOB
use simple_defs_fname,               only: NIL, FINAL_STATE_FBODY, PPROC_SUFFIX, MIRR_SUFFIX, MRC_EXT
use simple_defs_consensus,           only: CONSENSUS_REFERENCE_FNAME, CONSENSUS_PACKAGE_ROOT, CONSENSUS_PACKAGE_STK_FNAME, &
    &CONSENSUS_PACKAGE_README_FNAME, CONSENSUS_PACKAGE_MAP_DIR
use simple_error,                    only: simple_exception
use simple_string,                   only: string
use simple_string_utils,             only: int2str, int2str_pad, fmt_dec
use simple_fileio,                   only: basename, get_fpath, simple_copy_file
use simple_syslib,                   only: simple_abspath, simple_mkdir, simple_rmdir, simple_chdir, simple_getcwd, &
    &simple_list_files, simple_rename, file_exists, dir_exists
use simple_parameters,               only: parameters
use simple_cmdline,                  only: cmdline
use simple_oris,                     only: oris
use simple_sp_project,               only: sp_project
use simple_ptcl_consolidation,       only: consolidate_ptcl_stacks
use simple_ptcl_consensus_reference, only: write_consensus_reference, read_consensus_reference
implicit none
public :: check_package_request, write_consensus_package, publish_consensus_package
private
#include "simple_local_flags.inc"

contains

    ! Before params%new changes directory: package_dir made absolute, new, in an existing folder, and the keys the
    ! package needs present
    subroutine check_package_request( cline )
        class(cmdline), intent(inout) :: cline
        type(string) :: dir, parent, name
        if( .not.cline%defined('package_dir') ) return
        if( cline%get_carg('consensus') == 'state' .or. cline%get_carg('oritype') /= 'ptcl3D' )then
            THROW_HARD('package_dir requires a 3D pose or joint consensus')
        endif
        if( .not.cline%defined('mskdiam') ) THROW_HARD('package_dir requires mskdiam')
        if( cline%get_rarg('mskdiam') <= 0. ) THROW_HARD('package_dir requires a positive mskdiam')
        dir = simple_abspath(cline%get_carg('package_dir'), check_exists=.false.)
        do while( dir%strlen_trim() > 1 )
            if( dir%to_char([dir%strlen_trim(),dir%strlen_trim()]) /= '/' ) exit
            dir = dir%to_char([1,dir%strlen_trim()-1])
        enddo
        name = basename(dir)
        if( name%strlen_trim() == 0 .or. name == '.' .or. name == '..' ) THROW_HARD('package_dir needs a folder name')
        if( file_exists(dir) ) THROW_HARD('The package folder exists already: '//dir%to_char())
        parent = get_fpath(dir)
        if( .not.dir_exists(parent) ) THROW_HARD('No folder for the package: '//parent%to_char())
        call cline%set('package_dir', dir)
    end subroutine check_package_request

    ! Writes the package into a hidden folder beside package_dir, which publish_consensus_package renames into
    ! place. The package carries the target's selected particles with their 2D information as the consensus runs
    ! started from (ptcl2D, cls2D, the class FRCs, optics); ptcl3D is the 2D field without angles.
    subroutine write_consensus_package( params, target, states, supported, nprojects, pending )
        use simple_rec3D_strategy,  only: run_rec3D
        use simple_final_halfmaps,  only: reset_final_halfmaps, publish_final_fsc, final_fsc_valid
        use simple_refine3D_fnames, only: refine3D_state_vol_fname, refine3D_fsc_fname
        use simple_defs_solve3D,    only: FINAL_REC_MAXITS_FLOOR
        use simple_ptcl_layout,     only: ptcl_image_digest
        class(parameters), intent(in) :: params
        class(sp_project), intent(in) :: target       ! as read, its ptcl3D field holding the consensus poses
        integer,           intent(in) :: states(:)    ! consensus state of every target row
        logical,           intent(in) :: supported(:) ! rows whose consensus pose is published
        integer,           intent(in) :: nprojects
        character(len=*),  intent(in) :: pending
        type(sp_project) :: pkg, back
        type(cmdline)    :: cline_rec
        type(oris)       :: ref, readback
        type(string)     :: name, staging, root, frcs, frcs_name, rec_dir, rec_proj, run_dir, fname, map_dir
        type(string), allocatable :: files(:)
        integer,      allocatable :: rows(:), pstates(:)
        logical,      allocatable :: psupported(:)
        character(len=512) :: msg
        character(len=32)  :: pgrp
        integer            :: n, nsel, r, i, s, nstates, nposes
        logical            :: l_frcs
        name    = basename(params%package_dir)
        staging = staging_dir(params%package_dir, pending)
        root    = CONSENSUS_PACKAGE_ROOT//'/'//name%to_char()
        n       = target%os_ptcl2D%get_noris()
        if( n /= size(states) .or. target%os_ptcl3D%get_noris() /= n ) THROW_HARD('The target rows differ from the consensus')
        allocate(rows, source=pack([(r,r=1,n)], target%os_ptcl2D%get_all_asint('state') > 0))
        nsel = size(rows)
        if( nsel < 1 ) THROW_HARD('No selected particles to package')
        do r = 1,n
            if( states(r) > 0 .and. target%os_ptcl2D%get_state(r) <= 0 ) THROW_HARD('A consensus particle is deselected in ptcl2D')
        enddo
        do r = 1,nsel
            if( target%os_ptcl2D%get_int(rows(r),'eo') /= target%os_ptcl3D%get_int(rows(r),'eo') )then
                THROW_HARD('The halves of ptcl2D and ptcl3D differ; the package carries the 2D halves')
            endif
        enddo
        call target%get_frcs(frcs, 'frc2D', fail=.false.)
        l_frcs = frcs /= NIL
        if( l_frcs )then
            if( .not.file_exists(frcs) ) THROW_HARD('The class FRCs of the target are missing: '//frcs%to_char())
            frcs_name = basename(frcs)
        endif
        call simple_mkdir(get_fpath(staging), verbose=.false.)
        call simple_mkdir(staging, verbose=.false.)
        ! the 2D record of the target; micrographs, 3D classes, maps and class averages stay behind
        call pkg%os_stk%copy(target%os_stk)
        call pkg%os_ptcl2D%copy(target%os_ptcl2D)
        if( target%os_cls2D%get_noris() > 0 ) call pkg%os_cls2D%copy(target%os_cls2D)
        if( target%os_optics%get_noris() > 0 ) call pkg%os_optics%copy(target%os_optics)
        if( target%compenv%get_noris() > 0 ) call pkg%compenv%copy(target%compenv)
        call strip_3D
        if( l_frcs )then
            call simple_copy_file(frcs, staging//'/'//frcs_name%to_char())
            call pkg%add_frcs2os_out(staging//'/'//frcs_name%to_char(), 'frc2D')
        endif
        call consolidate_ptcl_stacks(pkg, staging//'/'//CONSENSUS_PACKAGE_STK_FNAME)
        if( pkg%os_ptcl2D%get_noris() /= nsel ) THROW_HARD('Selected particles lie in deselected stacks')
        call pkg%os_stk%delete_entry('boxfile')
        ! the consensus on the package's rows, which also binds the target's selected rows it was copied from
        pstates    = states(rows)
        psupported = supported(rows)
        nposes     = count(psupported .and. pstates > 0)
        call ref%copy(pkg%os_ptcl3D)
        do r = 1,nsel
            call ref%set_euler(r, target%os_ptcl3D%get_euler(rows(r)))
            call ref%set_shift(r, target%os_ptcl3D%get_2Dshift(rows(r)))
        enddo
        fname = staging//'/'//CONSENSUS_REFERENCE_FNAME
        call write_consensus_reference(fname%to_char(), pkg, ref, pstates, psupported, params%pgrp, params%consensus, &
            &nprojects, ptcl_image_digest(target, target%os_ptcl3D, rows))
        call reconstruct
        call write_project
        call check_package
        call write_readme
        write(logfhandle,'(a,i0,2a)') '>>> PACKAGED ', nsel, ' PARTICLES FOR ', params%package_dir%to_char()
        call pkg%kill
        call back%kill
        call ref%kill
        call readback%kill
        call cline_rec%kill

    contains

        ! ptcl3D is the 2D field without angles, as an import of 2D particles makes it
        subroutine strip_3D
            call pkg%os_ptcl3D%copy(pkg%os_ptcl2D)
            call pkg%os_ptcl3D%set_all2single('e1', 0.)
            call pkg%os_ptcl3D%set_all2single('e2', 0.)
            call pkg%os_ptcl3D%set_all2single('e3', 0.)
        end subroutine strip_3D

        ! A particle final of the supported consensus poses in a scratch folder: its FSC measured in the density
        ! mask of the half-map average and corrected by phase randomization. The files its record binds, its display,
        ! working map and corrected FSC come into the package's map folder under their names; the rest stays behind
        subroutine reconstruct
            do r = 1,nsel
                if( psupported(r) .and. pstates(r) > 0 )then
                    call pkg%os_ptcl3D%set_state(r, pstates(r))
                    call pkg%os_ptcl3D%set(r, 'updatecnt', 1)
                else
                    call pkg%os_ptcl3D%set_state(r, 0)
                endif
                call pkg%os_ptcl3D%set_euler(r, ref%get_euler(r))
                call pkg%os_ptcl3D%set_shift(r, ref%get_2Dshift(r))
            enddo
            nstates  = maxval(pstates, mask=psupported)
            rec_dir  = get_fpath(staging)//'rec'
            rec_proj = rec_dir//'/package_rec.simple'
            call simple_mkdir(rec_dir, verbose=.false.)
            call pkg%update_projinfo(rec_proj)
            call pkg%write(rec_proj)
            call strip_3D
            call simple_getcwd(run_dir)
            call simple_chdir(rec_dir)
            call reset_final_halfmaps(nstates)
            call cline_rec%set('prg',            'reconstruct3D')
            call cline_rec%set('projfile',       rec_proj)
            call cline_rec%set('mkdir',          'no')
            call cline_rec%set('oritype',        'ptcl3D')
            call cline_rec%set('nstates',        nstates)
            call cline_rec%set('pgrp',           trim(params%pgrp))
            call cline_rec%set('mskdiam',        params%mskdiam)
            call cline_rec%set('objfun',         'cc')
            call cline_rec%set('ml_reg',         'no')
            call cline_rec%set('filt_mode',      'none')
            call cline_rec%set('final_halfmaps', 'yes')
            call cline_rec%set('maxits_rec',     FINAL_REC_MAXITS_FLOOR)
            call cline_rec%set('nthr',           params%nthr)
            write(logfhandle,'(a,i0,a)') '>>> PACKAGE MAPS: particle final of ', nposes, ' consensus poses'
            call run_rec3D(cline_rec)
            call publish_final_fsc(nstates, pkg%get_box(), pkg%get_smpd())
            call simple_chdir(run_dir)
            CWD_GLOB = run_dir%to_char()
            map_dir = staging//'/'//CONSENSUS_PACKAGE_MAP_DIR
            call simple_mkdir(map_dir, verbose=.false.)
            call simple_list_files(rec_dir%to_char()//'/*', files)
            do i = 1,size(files)
                fname = basename(files(i))
                if( ships(fname) ) call simple_rename(files(i), map_dir//'/'//fname%to_char())
            enddo
            call simple_rmdir(rec_dir)
            ! the record still binds its files where they are shipped
            do s = 1,nstates
                if( .not.any(psupported .and. pstates == s) ) cycle
                if( .not.final_fsc_valid(map_dir, s, pkg%get_box(), pkg%get_smpd()) )then
                    THROW_HARD('The final record of the package does not bind its maps, state '//int2str(s))
                endif
            enddo
        end subroutine reconstruct

        ! a state's final under its stem but the mirrored display, its working map and its corrected FSC
        logical function ships( fname )
            class(string), intent(in) :: fname
            type(string) :: stem, vol, fsc
            integer      :: st
            ships = .false.
            do st = 1,nstates
                stem = FINAL_STATE_FBODY//int2str_pad(st,2)
                vol  = refine3D_state_vol_fname(st)
                fsc  = refine3D_fsc_fname(st)
                if( index(fname%to_char(), stem%to_char()) == 1 )then
                    ships = fname /= stem//PPROC_SUFFIX//MIRR_SUFFIX//MRC_EXT
                else
                    ships = fname == vol
                    if( .not.ships ) ships = fname == fsc
                endif
                if( ships ) return
            enddo
        end function ships

        ! the package's project names its files under root; no machine of ours, run or seed is recorded in it
        subroutine write_project
            do i = 1,pkg%get_nstks()
                call pkg%os_stk%set(i, 'stk', root//'/'//CONSENSUS_PACKAGE_STK_FNAME)
            enddo
            if( l_frcs ) call pkg%os_out%set(1, 'frcs', root//'/'//frcs_name%to_char())
            call pkg%projinfo%kill
            call pkg%compenv%kill
            call pkg%jobproc%kill
            call pkg%update_projinfo(root//'/'//name%to_char()//'.simple')
            call pkg%write(staging//'/'//name%to_char()//'.simple')
        end subroutine write_project

        ! The written project read back: its rows, files and consensus agree, and it holds no 3D orientation
        subroutine check_package
            call back%read(staging//'/'//name%to_char()//'.simple')
            if( back%os_ptcl2D%get_noris() /= nsel .or. back%os_ptcl3D%get_noris() /= nsel )then
                THROW_HARD('The package project lost particles')
            endif
            do i = 1,back%get_nstks()
                fname = back%os_stk%get_str(i, 'stk')
                if( fname /= root//'/'//CONSENSUS_PACKAGE_STK_FNAME ) THROW_HARD('The package project names another stack')
            enddo
            call back%get_frcs(fname, 'frc2D', fail=.false.)
            if( l_frcs )then
                if( fname /= root//'/'//frcs_name%to_char() ) THROW_HARD('The package project names other class FRCs')
                if( .not.file_exists(staging//'/'//frcs_name%to_char()) ) THROW_HARD('The package lacks its class FRCs')
            else if( fname /= NIL )then
                THROW_HARD('The package project names class FRCs the target has not')
            endif
            if( back%os_cls2D%get_noris() /= target%os_cls2D%get_noris() ) THROW_HARD('The package project lost classes')
            if( any(abs(back%os_ptcl3D%get_all('e1')) > 0.) .or. any(abs(back%os_ptcl3D%get_all('e2')) > 0.) .or. &
                &any(abs(back%os_ptcl3D%get_all('e3')) > 0.) ) THROW_HARD('The package project holds 3D orientations')
            fname = staging//'/'//CONSENSUS_REFERENCE_FNAME
            call read_consensus_reference(fname, back, readback, pgrp, msg)
            if( len_trim(msg) > 0 ) THROW_HARD('The package consensus does not bind its project: '//trim(msg))
            if( count(readback%get_all_asint('state') > 0) /= nposes ) THROW_HARD('The package consensus lost poses')
        end subroutine check_package

        subroutine write_readme
            character(len=:), allocatable :: proj
            integer :: u
            proj = name%to_char()//'.simple'
            open(newunit=u, file=staging%to_char()//'/'//CONSENSUS_PACKAGE_README_FNAME, status='new', action='write')
            write(u,'(a)') '# SIMPLE consensus dataset '//name%to_char()
            write(u,'(a)') '#'
            write(u,'(a)') '# '//CONSENSUS_PACKAGE_STK_FNAME//'  '//int2str(nsel)//' particles, box '// &
                &int2str(pkg%get_box())//', '//fmt_dec(pkg%get_smpd(),4)//' A per pixel'
            write(u,'(a)') '# '//proj//'  the SIMPLE project of these particles: their selection, 2D classes, in-plane'
            write(u,'(a)') '#   angles, 2D shifts, halves and CTF, as the consensus runs started from; no 3D orientations'
            write(u,'(a)') '#   and no class averages'
            if( l_frcs ) write(u,'(a)') '# '//frcs_name%to_char()//'  the FRCs of the 2D classes, which solve3D reads'
            write(u,'(a)') '# '//CONSENSUS_REFERENCE_FNAME//'  the consensus orientations of '//int2str(nposes)// &
                &' particles: '//trim(params%consensus)//' consensus of '//int2str(nprojects)//' SIMPLE runs, point group '// &
                &trim(params%pgrp)
            write(u,'(a)') '# '//CONSENSUS_PACKAGE_MAP_DIR//'/  the final reconstruction of the consensus orientations, one set per'
            write(u,'(a)') '#   state SS under SIMPLE''s names: rec_final_stateSS.mrc, the map, is the average of its halves'
            write(u,'(a)') '#   rec_final_stateSS_even.mrc and _odd.mrc; _pproc.mrc is its sharpened display; _mask.mrc is'
            write(u,'(a)') '#   the density mask of the FSC; _fsc.tsv holds the unmasked, masked, phase-randomized and'
            write(u,'(a)') '#   corrected FSC, with the corrected resolutions at FSC 0.5 and 0.143 in its header;'
            write(u,'(a)') '#   recvol_stateSS.mrc is the working map and fsc_stateSS.bin the corrected FSC'
            write(u,'(a)') '#'
            write(u,'(a)') '# The consensus and its maps come from these images and from SIMPLE''s own runs: a reference'
            write(u,'(a)') '# to compare against, not independent truth.'
            write(u,'(a)') '#'
            write(u,'(a)') '# The project names its files under '//root%to_char()//', and SIMPLE cannot use it before'
            write(u,'(a)') '# update_project has replaced that by this folder. Run from an empty directory, with D the'
            write(u,'(a)') '# absolute path of this folder. Add the solve3D options you want to test; the last command'
            write(u,'(a)') '# scores the run against the consensus.'
            write(u,'(a)') 'D=/absolute/path/to/'//name%to_char()
            write(u,'(a)') 'simple_exec prg=update_project projfile=$D/'//proj//' old_root='//root%to_char()// &
                &' new_root=$D projfile_out=$PWD/'//proj
            if( nstates > 1 )then
                write(u,'(a)') 'simple_exec prg=solve3D pgrp='//trim(params%pgrp)//' mskdiam='//fmt_dec(params%mskdiam,1)// &
                    &' nstates='//int2str(nstates)//' nthr=<threads>'
            else
                write(u,'(a)') 'simple_exec prg=solve3D pgrp='//trim(params%pgrp)//' mskdiam='//fmt_dec(params%mskdiam,1)// &
                    &' nthr=<threads>'
            endif
            write(u,'(a)') 'simple_exec prg=ptcl_consensus_report projfile=1_solve3D/'//proj//' infile=$D/'// &
                &CONSENSUS_REFERENCE_FNAME
            close(u)
        end subroutine write_readme

    end subroutine write_consensus_package

    ! The finished package takes its place; the hidden folder that held it goes
    subroutine publish_consensus_package( params, pending )
        class(parameters), intent(in) :: params
        character(len=*),  intent(in) :: pending
        type(string) :: staging
        integer      :: status
        staging = staging_dir(params%package_dir, pending)
        call simple_rename(staging, params%package_dir)
        call simple_rmdir(get_fpath(staging), status)
        write(logfhandle,'(2a)') '>>> WROTE THE DATASET PACKAGE ', params%package_dir%to_char()
    end subroutine publish_consensus_package

    ! <parent>/.<name><pending>/<name>: the package keeps its name while it is written
    function staging_dir( package_dir, pending ) result( dir )
        class(string),    intent(in) :: package_dir
        character(len=*), intent(in) :: pending
        type(string) :: dir, name
        name = basename(package_dir)
        dir  = get_fpath(package_dir)//'.'//name%to_char()//pending//'/'//name%to_char()
    end function staging_dir

end module simple_ptcl_consensus_package
