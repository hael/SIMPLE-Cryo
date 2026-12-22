!@descr: the supported 3D poses of a particle consensus as a small text file, and the reference field it gives a project
module simple_ptcl_consensus_reference
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs_consensus,         only: CONSENSUS_REFERENCE_FORMAT, SAMPLING_TOL
use simple_error,                  only: simple_exception
use simple_oris,                   only: oris
use simple_sp_project,             only: sp_project
use simple_string,                 only: string
use simple_string_utils,           only: int2str, fmt_dec
use simple_ptcl_layout,            only: ptcl_image_digest
implicit none
public :: write_consensus_reference, read_consensus_reference
private
#include "simple_local_flags.inc"

character(len=*), parameter :: COLUMNS = 'particle,half,state,e1,e2,e3,x,y'

contains

    ! One line per supported pose: project row, half, state, Euler angles in degrees and shift in pixels of the
    ! project's sampling. The header names the images by digest, so the file stays valid when the data move, and
    ! for a project made of another's selected rows, the images of those rows (source_images).
    subroutine write_consensus_reference( fname, project, particles, states, supported, pgrp, consensus, nprojects, &
        &source_images )
        character(len=*),         intent(in)    :: fname
        class(sp_project),        intent(inout) :: project
        class(oris),              intent(in)    :: particles
        integer,                  intent(in)    :: states(:)
        logical,                  intent(in)    :: supported(:)
        character(len=*),         intent(in)    :: pgrp, consensus
        integer,                  intent(in)    :: nprojects
        integer(int64), optional, intent(in)    :: source_images ! ptcl_image_digest of the source's selected rows
        real    :: euls(3), xy(2)
        integer :: u, row, ios
        if( size(states) /= particles%get_noris() .or. size(supported) /= size(states) )then
            THROW_HARD('Consensus reference rows differ from the particle field')
        endif
        open(newunit=u, file=fname, status='new', action='write', iostat=ios)
        if( ios /= 0 ) THROW_HARD('Cannot create consensus reference '//fname)
        write(u,'(a)')    '# ptcl_consensus reference'
        write(u,'(a,i0)') '# format=',    CONSENSUS_REFERENCE_FORMAT
        write(u,'(2a)')   '# pgrp=',      trim(pgrp)
        write(u,'(2a)')   '# consensus=', trim(consensus)
        write(u,'(a,i0)') '# nprojects=', nprojects
        write(u,'(a,i0)') '# nptcls=',    size(states)
        write(u,'(a,i0)') '# box=',       project%get_box()
        write(u,'(2a)')   '# smpd=',      fmt_dec(project%get_smpd(), 6)
        write(u,'(a,i0)') '# images=',    ptcl_image_digest(project, particles)
        if( present(source_images) ) write(u,'(a,i0)') '# source_images=', source_images
        write(u,'(a,i0)') '# active=',    count(states > 0)
        write(u,'(a,i0)') '# supported=', count(supported .and. states > 0)
        write(u,'(a)')    COLUMNS
        do row = 1,size(states)
            if( states(row) <= 0 ) cycle
            if( .not. supported(row) ) cycle
            euls = particles%get_euler(row)
            xy   = particles%get_2Dshift(row)
            write(u,'(3(i0,","),a,4(",",a))') row, particles%get_int(row,'eo'), states(row), fmt_dec(euls(1),4), &
                &fmt_dec(euls(2),4), fmt_dec(euls(3),4), fmt_dec(xy(1),3), fmt_dec(xy(2),3)
        enddo
        close(u)
    end subroutine write_consensus_reference

    ! A ptcl3D-like field over the project's rows: a supported row has its state, half, pose and updatecnt=1, any
    ! other row state 0. The images must be the project's own, or, under source_images, its selected rows (ptcl2D
    ! state > 0) in order. msg is empty on success, else names the refusal.
    subroutine read_consensus_reference( fname, project, reference, pgrp, msg )
        class(string),     intent(in)    :: fname
        class(sp_project), intent(inout) :: project
        class(oris),       intent(inout) :: reference
        character(len=*),  intent(out)   :: pgrp, msg
        integer, allocatable :: rowmap(:), selected(:)
        character(len=512) :: line, key, val
        integer(int64)     :: images, source_images, digest
        real               :: smpd, project_smpd, euls(3), xy(2)
        integer            :: u, ios, version, nptcls, box, project_box, nsupported, row, half, state, last, nrows, pos, n
        integer            :: i
        msg           = ''
        pgrp          = ''
        version       = 0
        nptcls        = -1
        box           = -1
        nsupported    = -1
        smpd          = -1.
        images        = 0_int64
        source_images = 0_int64
        open(newunit=u, file=fname%to_char(), status='old', action='read', iostat=ios)
        if( ios /= 0 )then
            msg = 'Cannot open consensus reference '//fname%to_char()
            return
        endif
        do
            read(u,'(a)',iostat=ios) line
            if( ios /= 0 )then
                call refuse('The consensus reference has no particle table')
                return
            endif
            if( line(1:1) /= '#' ) exit
            pos = index(line,'=')
            if( pos == 0 ) cycle
            key = adjustl(line(2:pos-1))
            val = adjustl(line(pos+1:))
            select case(trim(key))
                case('format')
                    read(val,*,iostat=ios) version
                case('pgrp')
                    pgrp = trim(val)
                case('nptcls')
                    read(val,*,iostat=ios) nptcls
                case('box')
                    read(val,*,iostat=ios) box
                case('smpd')
                    read(val,*,iostat=ios) smpd
                case('images')
                    read(val,*,iostat=ios) images
                case('source_images')
                    read(val,*,iostat=ios) source_images
                case('supported')
                    read(val,*,iostat=ios) nsupported
            end select
            if( ios /= 0 )then
                call refuse('Unreadable consensus reference entry '//trim(key))
                return
            endif
        enddo
        if( version /= CONSENSUS_REFERENCE_FORMAT )then
            call refuse('Unsupported consensus reference format '//int2str(version))
            return
        endif
        if( trim(line) /= COLUMNS .or. len_trim(pgrp) == 0 .or. nsupported < 1 )then
            call refuse('Incomplete consensus reference header')
            return
        endif
        n = project%os_ptcl3D%get_noris()
        ! reference row k is project row rowmap(k): the same rows, or the selected rows of its source
        if( nptcls == n .and. images /= 0_int64 )then
            digest = ptcl_image_digest(project, project%os_ptcl3D)
            if( digest == images ) rowmap = [(i,i=1,n)]
        endif
        if( .not.allocated(rowmap) .and. source_images /= 0_int64 .and. project%os_ptcl2D%get_noris() == n )then
            selected = pack([(i,i=1,n)], project%os_ptcl2D%get_all_asint('state') > 0)
            if( size(selected) == nptcls )then
                digest = ptcl_image_digest(project, project%os_ptcl3D, selected)
                if( digest == source_images ) rowmap = selected
            endif
        endif
        if( .not.allocated(rowmap) )then
            if( source_images /= 0_int64 )then
                call refuse('The project holds neither the particles of the consensus reference nor, as its selected '// &
                    &'particles, those they were copied from')
            else if( nptcls /= n )then
                call refuse('The consensus reference describes '//int2str(nptcls)//' particles, the project '//int2str(n))
            else
                call refuse('The project rows are not the images of the consensus reference')
            endif
            return
        endif
        project_box  = project%get_box()
        project_smpd = project%get_smpd()
        if( box /= project_box .or. abs(smpd - project_smpd) > SAMPLING_TOL )then
            call refuse('Box or sampling differ from the consensus reference')
            return
        endif
        call reference%new(n, is_ptcl=.true.)
        do row = 1,n
            call reference%set_state(row, 0)
            ! The digest has matched the images, so the rows can name them as the project does.
            call reference%set(row, 'stkind', project%os_ptcl3D%get_int(row,'stkind'))
            call reference%set(row, 'indstk', project%os_ptcl3D%get_int(row,'indstk'))
        enddo
        last  = 0
        nrows = 0
        do
            read(u,'(a)',iostat=ios) line
            if( is_iostat_end(ios) ) exit
            if( ios == 0 ) read(line,*,iostat=ios) row, half, state, euls, xy
            if( ios /= 0 )then
                call refuse('Unreadable consensus reference row after particle '//int2str(last))
                return
            endif
            if( row <= last .or. row > nptcls )then
                call refuse('Consensus reference rows must increase within the project, at '//int2str(row))
                return
            endif
            if( half < 0 .or. half > 1 .or. state < 1 )then
                call refuse('Invalid half or state of consensus reference particle '//int2str(row))
                return
            endif
            call reference%set_state(rowmap(row), state)
            call reference%set(rowmap(row), 'eo', half)
            call reference%set(rowmap(row), 'updatecnt', 1)
            call reference%set_euler(rowmap(row), euls)
            call reference%set_shift(rowmap(row), xy)
            last  = row
            nrows = nrows + 1
        enddo
        close(u)
        if( nrows /= nsupported )then
            msg = 'The consensus reference holds '//int2str(nrows)//' poses, its header '//int2str(nsupported)
            call reference%kill
        endif

    contains

        subroutine refuse( reason )
            character(len=*), intent(in) :: reason
            msg = reason
            close(u)
            call reference%kill
        end subroutine refuse

    end subroutine read_consensus_reference

end module simple_ptcl_consensus_reference
