!@descr: module defining utility procedures for the simple_ui modules
module simple_ui_utils
use simple_ui_program, only: category_descriptor, ui_program
use simple_ui_hash,    only: ui_hash
use simple_error,      only: simple_exception
implicit none
#include "simple_local_flags.inc"

contains

    subroutine add_ui_program( prg_name, ui_prg_instance, prgtab, category )
        character(len=*),          intent(in)    :: prg_name
        class(ui_program), target, intent(inout) :: ui_prg_instance
        class(ui_hash),            intent(inout) :: prgtab
        type(category_descriptor), intent(in)    :: category
        character(len=:), allocatable :: k
        k = trim(adjustl(prg_name))
        if( prgtab%has_key(k) )then
            THROW_HARD('Key: '//k//' already in ui_hash')
        endif
        call ui_prg_instance%set_category(category)
        call prgtab%set_ui_program(k, ui_prg_instance)
    end subroutine add_ui_program

    subroutine add_3D_layout_inputs( prg, require_parts )
        use simple_ui_params_common, only: mlx, nparts, nthr
        use simple_ui_program,       only: UI_COMP
        use simple_ui_visibility,    only: UI_VIS_STANDARD, UI_VIS_DEVELOPER
        type(ui_program), intent(inout) :: prg
        logical,          intent(in)    :: require_parts
        call prg%add_input(UI_COMP, nparts, label_override='Number of parts', &
            &help_override='Use 0 to plan local workers automatically or a positive count to fix the number of parts', &
            &required_override=require_parts, group='compute', visibility=UI_VIS_STANDARD)
        call prg%add_input(UI_COMP, nthr, label_override='Threads per part', &
            &help_override='Omit or use 0 to divide available cores evenly among local workers. Give a positive count per part on a cluster', &
            &required_override=.false., group='compute', visibility=UI_VIS_STANDARD, preserve_default=.true.)
        call prg%add_input(UI_COMP, mlx, group='compute', visibility=UI_VIS_DEVELOPER)
    end subroutine add_3D_layout_inputs

end module simple_ui_utils
