!@descr: 2D strategy for exhaustive projection matching with greedy in-plane search
module simple_strategy2D_greedy
use simple_pftc_srch_api
use simple_strategy2D_alloc,   only: s2D
use simple_eul_prob_tab_utils, only: record_shift_state
use simple_parameters,         only: parameters
use simple_strategy2D,         only: strategy2D
use simple_strategy2D_srch,    only: strategy2D_spec
use simple_oris,               only: oris
use simple_builder,            only: builder
implicit none

public :: strategy2D_greedy
private

#include "simple_local_flags.inc"

type, extends(strategy2D) :: strategy2D_greedy
  contains
    procedure          :: new  => new_greedy
    procedure          :: srch => srch_greedy
    procedure          :: kill => kill_greedy
    procedure, private :: commit_batch_pose
end type strategy2D_greedy

contains

    subroutine new_greedy( self, params, spec, build )
        class(strategy2D_greedy), intent(inout) :: self
        class(parameters),        intent(in)    :: params
        class(strategy2D_spec),   intent(inout) :: spec
        class(builder),           intent(in)    :: build
        call self%s%new( params, spec, build )
        self%spec = spec
    end subroutine new_greedy

    subroutine srch_greedy( self, os )
        class(strategy2D_greedy), intent(inout) :: self
        class(oris),              intent(inout) :: os
        integer :: iref,inpl_ind
        real    :: corrs(self%s%nrots),inpl_corr,corr,shift_eval(2)
        if( os%get_state(self%s%iptcl) > 0 )then
            ! the card searched every populated class with its shifts: its pose is the search's
            if( self%s%has_pose() )then
                call self%commit_batch_pose(os)
                return
            endif
            ! Prep
            call self%s%prep4srch(os)
            ! shift search on previous best reference
            call self%s%inpl_srch_first
            ! greedy search
            corr = -huge(corr)
            do iref=1,self%s%nrefs
                if( s2D%cls_pops(iref) == 0 )cycle
                ! Evaluate each class at the current shift seed.
                if( self%s%l_sh_first )then
                    shift_eval = self%s%xy_first
                else
                    shift_eval = [0.,0.]
                endif
                ! the class's best rotation from the matching device's row where the batch was scored there
                if( .not. self%s%card_row(iref, inpl_corr, inpl_ind) )then
                    ! a particle on the device has no score but its rows'
                    if( self%s%b_ptr%pftc%ptcls_held() ) cycle
                    call self%s%b_ptr%pftc%gen_objfun_vals(iref, self%s%iptcl, shift_eval, corrs)
                    call self%s%note_origin_best(iref, shift_eval, corrs)
                    inpl_ind  = maxloc(corrs, dim=1)
                    inpl_corr = corrs(inpl_ind)
                endif
                ! under the key every class's stored-shift score: the disk's joint in-plane screen picks its candidate pool from them
                if( self%s%l_map ) call self%s%store_solution(iref, inpl_ind, inpl_corr)
                ! updates global best
                if( inpl_corr > corr )then
                    corr              = inpl_corr
                    self%s%best_class = iref
                    self%s%best_corr  = inpl_corr
                    self%s%best_rot   = inpl_ind
                endif
            end do
            self%s%nrefs_eval = self%s%nrefs
            call self%s%inpl_srch
            call self%s%store_solution(self%s%best_class, self%s%best_rot, self%s%best_corr)
            call self%s%assign_ori(os)
        else
            call os%reject(self%s%iptcl)
        endif
    end subroutine srch_greedy

    ! The particle's best pose from the batch's match on the card, committed; nothing of the particle is read here, whose
    ! transform is on the card alone. The shift was found on the pass's own band, so its width is the next search's prior,
    ! as after the tables' fill
    subroutine commit_batch_pose( self, os )
        class(strategy2D_greedy), intent(inout) :: self
        class(oris),              intent(inout) :: os
        integer :: icls, inpl
        real    :: corr, sh(2), width
        call self%s%prep4srch(os)
        self%s%nrefs_eval = self%s%nrefs
        call self%s%batch_pose(icls, inpl, corr, sh, width)
        self%s%best_class = icls
        self%s%best_rot   = inpl
        self%s%best_corr  = corr
        self%s%best_shvec = sh
        call record_shift_state(os, self%s%iptcl, norm2(sh), width, self%s%p_ptr%shift_sigma, self%s%p_ptr%smpd,&
            &self%s%p_ptr%box, self%s%p_ptr%trs, self%s%b_ptr%pftc%get_kfromto())
        call self%s%store_solution(icls, inpl, corr)
        call self%s%assign_ori(os)
    end subroutine commit_batch_pose

    subroutine kill_greedy( self )
        class(strategy2D_greedy), intent(inout) :: self
        call self%s%kill
    end subroutine kill_greedy

end module simple_strategy2D_greedy
