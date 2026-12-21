!@descr: 3D strategy for projection matching by stochastic hill climbing
module simple_strategy3D_shc
use, intrinsic :: iso_fortran_env, only: int64
use simple_core_module_api
use simple_strategy3D_alloc, only: s3D, ref_state_from_index
use simple_strategy3D_utils, only: extract_peak_ori
use simple_parameters,       only: parameters
use simple_oris,             only: oris
use simple_strategy3D_pftc,  only: strategy3D_pftc
use simple_strategy3D_srch,  only: strategy3D_spec
implicit none

public :: strategy3D_shc
private
#include "simple_local_flags.inc"

type, extends(strategy3D_pftc) :: strategy3D_shc
  contains
    procedure :: new         => new_shc
    procedure :: srch        => srch_shc
    procedure :: oris_assign => oris_assign_shc
    procedure :: kill        => kill_shc
end type strategy3D_shc

contains

    subroutine new_shc( self, params, spec, build )
        use simple_builder, only: builder
        class(strategy3D_shc),  intent(inout) :: self
        class(parameters),      intent(in)    :: params
        class(strategy3D_spec), intent(inout) :: spec
        class(builder),         intent(in)    :: build
        call self%s%new(params, spec, build)
        self%spec = spec
    end subroutine new_shc

    subroutine srch_shc( self, os, ithr )
        class(strategy3D_shc), intent(inout) :: self
        class(oris),           intent(inout) :: os
        integer,               intent(in)    :: ithr
        integer  :: iref, isample, loc(1)
        real     :: inpl_corrs(self%s%nrots), corr
        real(dp) :: t_first, t_walk, t_inpl, t_end
        logical  :: l_row
        if( os%get_state(self%s%iptcl) > 0 )then
            ! set thread index
            self%s%ithr = ithr
            ! prep
            call self%s%prep4srch
            ! shift search on previous best reference
            t_first = omp_get_wtime()
            call self%s%inpl_srch_first
            t_walk  = omp_get_wtime()
            ! initialize
            self%s%nbetter    = 0
            self%s%nrefs_eval = 0
            ! the scores at the stored shift come from the batch's rows where the card made them
            l_row = self%s%has_row()
            ! search
            do isample=1,self%s%nrefs
                iref = s3D%srch_order(isample,self%s%ithr) ! set the stochastic reference index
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
                    ! update nbetter to keep track of how many improving solutions we have identified
                    if( corr > self%s%prev_corr ) self%s%nbetter = self%s%nbetter + 1
                    ! keep track of how many references we are evaluating
                    self%s%nrefs_eval = self%s%nrefs_eval + 1
                end if
                ! exit condition
                if( self%s%nbetter > 0 ) exit
            end do
            ! take care of the in-planes
            t_inpl = omp_get_wtime()
            call self%s%inpl_srch
            t_end  = omp_get_wtime()
            ! prepare weights and orientations
            call self%oris_assign
            ! the climb on its thread's record
            s3D%shc_walks(ithr)     = s3D%shc_walks(ithr) + 1_int64
            s3D%shc_refs_eval(ithr) = s3D%shc_refs_eval(ithr) + int(self%s%nrefs_eval, int64)
            if( self%s%nbetter == 0 ) s3D%shc_full(ithr) = s3D%shc_full(ithr) + 1_int64
            s3D%shc_secs(:,ithr)    = s3D%shc_secs(:,ithr) + [t_walk - t_first, t_inpl - t_walk, t_end - t_inpl]
        else
            call os%reject(self%s%iptcl)
        endif
    end subroutine srch_shc

    subroutine oris_assign_shc( self )
        class(strategy3D_shc), intent(inout) :: self
        call extract_peak_ori(self%s)
    end subroutine oris_assign_shc

    subroutine kill_shc( self )
        class(strategy3D_shc), intent(inout) :: self
        call self%s%kill
    end subroutine kill_shc

end module simple_strategy3D_shc
