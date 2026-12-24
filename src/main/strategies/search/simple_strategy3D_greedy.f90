!@descr: 3D strategy for exhaustive projection matching
module simple_strategy3D_greedy
use simple_core_module_api
use simple_strategy3D_alloc,   only: s3D, ref_state_from_index
use simple_strategy3D_utils,   only: assign_ori, extract_peak_ori
use simple_eul_prob_tab_utils, only: record_shift_state
use simple_parameters,         only: parameters
use simple_oris,               only: oris
use simple_strategy3D_pftc,    only: strategy3D_pftc
use simple_strategy3D_srch,    only: strategy3D_spec
implicit none

public :: strategy3D_greedy
private
#include "simple_local_flags.inc"

type, extends(strategy3D_pftc) :: strategy3D_greedy
  contains
    procedure          :: new         => new_greedy
    procedure          :: srch        => srch_greedy
    procedure          :: kill        => kill_greedy
    procedure          :: oris_assign => oris_assign_greedy
    procedure, private :: commit_batch_pose
end type strategy3D_greedy

! a committed pose that carries no posterior width of its shift
real, parameter :: NO_WIDTH = -1.

contains

    subroutine new_greedy( self, params, spec, build )
        use simple_builder, only: builder
        class(strategy3D_greedy), intent(inout) :: self
        class(parameters),        intent(in)    :: params
        class(strategy3D_spec),   intent(inout) :: spec
        class(builder),           intent(in)    :: build
        call self%s%new(params, spec, build)
        self%spec = spec
    end subroutine new_greedy

    subroutine srch_greedy( self, os, ithr )
        class(strategy3D_greedy), intent(inout) :: self
        class(oris),              intent(inout) :: os
        integer,                  intent(in)    :: ithr
        integer :: iref, isample, loc(1)
        real    :: inpl_corrs(self%s%nrots), corr
        logical :: l_row
        if( os%get_state(self%s%iptcl) > 0 )then
            ! set thread index
            self%s%ithr = ithr
            ! the card searched every reference with its shifts: its pose is the search's
            if( self%s%has_pose() )then
                call self%commit_batch_pose
                return
            endif
            ! prep
            call self%s%prep4srch
            ! shift search on previous best reference
            call self%s%inpl_srch_first
            ! the scores at the stored shift come from the batch's rows where the card made them
            l_row = self%s%has_row()
            ! search
            do isample=1,self%s%nrefs
                iref = s3D%srch_order(isample,self%s%ithr) ! set the reference index
                if( s3D%state_exists(ref_state_from_index(iref,self%s%nprojs)) )then
                    ! identify the top scoring in-plane angle
                    if( l_row )then
                        call self%s%row_best(iref, loc(1), corr)
                        call self%s%note_origin_score(iref, corr)
                    else
                        if( self%s%l_sh_first )then
                            call self%s%b_ptr%pftc%gen_objfun_vals(iref, self%s%iptcl, self%s%xy_first, inpl_corrs)
                        else
                            call self%s%b_ptr%pftc%gen_objfun_vals(iref, self%s%iptcl, [0.,0.],         inpl_corrs)
                            call self%s%note_origin_best(iref, [0.,0.], inpl_corrs)
                        endif
                        loc  = maxloc(inpl_corrs)
                        corr = inpl_corrs(loc(1))
                    endif
                    call self%s%store_solution(iref, loc(1), corr)
                endif
            end do
            ! in greedy mode, we evaluate all refs
            self%s%nrefs_eval = self%s%nrefs
            ! take care of the in-planes
            call self%s%inpl_srch
            ! prepare orientation
            call self%oris_assign
        else
            call os%reject(self%s%iptcl)
        endif
    end subroutine srch_greedy

    ! The particle's best pose from the batch's match on the card, committed; nothing of the particle is read here,
    ! whose transform may be on the card alone. Its shift comes from this pass's coarse band, so the pose carries no
    ! prior width: a particle not yet centred stays so, and the next search takes it over the disk
    subroutine commit_batch_pose( self )
        class(strategy3D_greedy), intent(inout) :: self
        integer :: ref, inpl
        real    :: corr, sh(2)
        call self%s%prep4prob
        self%s%nrefs_eval = self%s%nrefs
        call self%s%batch_pose(ref, inpl, corr, sh)
        call assign_ori(self%s, ref, inpl, corr, sh)
        call record_shift_state(self%s%b_ptr%spproj_field, self%s%iptcl, norm2(sh), NO_WIDTH, self%s%p_ptr%shift_sigma,&
            &self%s%p_ptr%smpd, self%s%p_ptr%box, self%s%p_ptr%trs, self%s%b_ptr%pftc%get_kfromto())
    end subroutine commit_batch_pose

    subroutine oris_assign_greedy( self )
        class(strategy3D_greedy), intent(inout) :: self
        call extract_peak_ori(self%s)
    end subroutine oris_assign_greedy

    subroutine kill_greedy( self )
        class(strategy3D_greedy), intent(inout) :: self
        call self%s%kill
    end subroutine kill_greedy

end module simple_strategy3D_greedy
