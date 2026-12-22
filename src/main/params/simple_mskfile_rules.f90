!@descr: the rules of a mask file (mskfile), the focus mask of 3D refinement: its automask mode, the programs that refuse it
module simple_mskfile_rules
implicit none

public :: automsk_with_mskfile, automsk_refusal, mskfile_program_refusal, standalone_reconstruct3D
public :: center_with_mskfile, set_mskfile_automsk
private

contains

    ! A mask file (mskfile) is a focus mask: it makes the automask mode file when automsk is not given; any other
    ! automsk given beside it, or file without it, stops the run (automsk_refusal)
    pure function automsk_with_mskfile( automsk, l_automsk_given, l_mskfile ) result( mode )
        character(len=*), intent(in) :: automsk
        logical,          intent(in) :: l_automsk_given, l_mskfile
        character(len=max(len(automsk),4)) :: mode
        mode = automsk
        if( l_mskfile .and. .not. l_automsk_given ) mode = 'file'
    end function automsk_with_mskfile

    ! why a run's automsk and mskfile stop it, blank when they agree
    pure function automsk_refusal( automsk, l_mskfile ) result( msg )
        character(len=*), intent(in) :: automsk
        logical,          intent(in) :: l_mskfile
        character(len=:), allocatable :: msg
        msg = ''
        if( l_mskfile .and. trim(automsk) /= 'file' )then
            msg = 'mskfile sets automsk=file; it does not run under automsk='//trim(automsk)
        else if( .not. l_mskfile .and. trim(automsk) == 'file' )then
            msg = 'automsk=file is set by a mskfile, the focus mask: give one'
        endif
    end function automsk_refusal

    ! a reconstruct3D that no refinement runs: neither the spherical pair of an iteration (sphere_fsc) nor a part
    pure logical function standalone_reconstruct3D( prg, l_sphere_fsc, l_part )
        character(len=*), intent(in) :: prg
        logical,          intent(in) :: l_sphere_fsc, l_part
        standalone_reconstruct3D = trim(prg) == 'reconstruct3D' .and. .not. l_sphere_fsc .and. .not. l_part
    end function standalone_reconstruct3D

    ! why a program refuses a mask file (mskfile), blank when it takes one: a reconstruct3D that no refinement runs,
    ! the wave reconstruction, which solves on the mskdiam sphere, and solve3D's programs
    pure function mskfile_program_refusal( prg, l_sphere_fsc, l_part ) result( msg )
        character(len=*), intent(in) :: prg
        logical,          intent(in) :: l_sphere_fsc, l_part
        character(len=:), allocatable :: msg
        msg = ''
        select case(trim(prg))
            case('reconstruct3D')
                if( standalone_reconstruct3D(prg, l_sphere_fsc, l_part) ) &
                    &msg = 'no point in giving mskfile to reconstruct3D: the focus mask acts on a refinement''s NU filter'
            case('reconstruct3D_wave')
                msg = 'reconstruct3D_wave solves on the mskdiam sphere; it takes no mskfile'
            case('solve3D','solve3D_cavgs','solve3D_addon')
                msg = trim(prg)//' takes no mskfile; give the focus mask to refine3D or refine3D_auto'
        end select
    end function mskfile_program_refusal

    ! the centring of a run (center): a mskfile is drawn in the reference's frame, so centring is off with one
    pure function center_with_mskfile( center, l_mskfile ) result( c )
        character(len=*), intent(in) :: center
        logical,          intent(in) :: l_mskfile
        character(len=max(len(center),3)) :: c
        c = center
        if( l_mskfile ) c = 'no'
    end function center_with_mskfile

    ! A mskfile makes a commander's automsk default file, before the commander sets its own; a given automsk stays
    subroutine set_mskfile_automsk( cline )
        use simple_cmdline, only: cmdline
        class(cmdline), intent(inout) :: cline
        if( cline%defined('automsk') .or. .not. cline%defined('mskfile') ) return
        call cline%set('automsk', trim(automsk_with_mskfile('no', .false., .true.)))
    end subroutine set_mskfile_automsk

end module simple_mskfile_rules
