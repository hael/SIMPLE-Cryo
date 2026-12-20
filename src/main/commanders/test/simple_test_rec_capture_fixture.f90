!@descr: a stand-in of the PCG device port that keeps what the reconstructor hands a solve (right-hand side, kernel, ML prior, preconditioner, masks) and solves nothing
! A test finalizes an operator on the host, then calls its solve with this device: the load and the weights are the
! host's finalized arrays, copied here, and the solve ends at once (a zero residual) with a zero solution.
module simple_test_rec_capture_fixture
use, intrinsic :: iso_fortran_env, only: real64
use simple_rec_device,             only: rec_device, pcg_step_norms
use simple_error,                  only: simple_exception
implicit none

public :: rec_capture_device
private
#include "simple_local_flags.inc"

type, extends(rec_device) :: rec_capture_device
    real, allocatable :: b(:,:,:), khat(:,:,:), ml_prior(:,:,:), env(:,:,:), precond(:,:,:), mask(:,:,:)
    real              :: lambda   = 0.
    logical           :: l_loaded = .false.
  contains
    procedure :: fold_rhs        => capture_fold_rhs
    procedure :: finalize_kernel => capture_finalize_kernel
    procedure :: filter          => capture_filter
    procedure :: load            => capture_load
    procedure :: set_weights     => capture_set_weights
    procedure :: finish          => capture_finish
    procedure :: kill            => capture_kill
    procedure :: norms           => capture_norms
    procedure :: residual        => capture_residual
    procedure :: rescale         => capture_rescale
    procedure :: zero_start      => capture_zero
    procedure :: precondition    => capture_scalar
    procedure :: first_direction => capture_zero
    procedure :: direction       => capture_direction
    procedure :: curvature       => capture_scalar
    procedure :: advance         => capture_advance
end type rec_capture_device

contains

    subroutine capture_fold_rhs( self, packed, rhs )
        class(rec_capture_device), intent(inout) :: self
        complex, contiguous,       intent(in)    :: packed(:,:,:)
        real,    contiguous,       intent(out)   :: rhs(:,:,:)
        rhs = 0.
        THROW_HARD('the capture device folds nothing: finalize on the host')
    end subroutine capture_fold_rhs

    subroutine capture_finalize_kernel( self, kernel, dep, floor )
        class(rec_capture_device), intent(inout) :: self
        real, contiguous,          intent(inout) :: kernel(:,:,:)
        real,                      intent(in)    :: dep(:), floor
        THROW_HARD('the capture device finalizes nothing: finalize on the host')
    end subroutine capture_finalize_kernel

    subroutine capture_filter( self, x, diagonal )
        class(rec_capture_device), intent(inout) :: self
        real, contiguous,          intent(inout) :: x(:,:,:)
        real, contiguous,          intent(in)    :: diagonal(:,:,:)
        THROW_HARD('the capture device filters nothing')
    end subroutine capture_filter

    subroutine capture_load( self, b, x, khat, lambda, ml_prior )
        class(rec_capture_device),  intent(inout) :: self
        real, contiguous,           intent(in)    :: b(:,:,:), x(:,:,:), khat(:,:,:)
        real,                       intent(in)    :: lambda
        real, optional, contiguous, intent(in)    :: ml_prior(:,:,:)
        call self%kill
        allocate(self%b, source=b)
        allocate(self%khat, source=khat)
        self%lambda = lambda
        if( present(ml_prior) ) allocate(self%ml_prior, source=ml_prior)
        self%l_loaded = .true.
        if( size(x) < 1 ) THROW_HARD('empty start; capture_load')
    end subroutine capture_load

    subroutine capture_set_weights( self, env, precond, mask )
        class(rec_capture_device),  intent(inout) :: self
        real, contiguous,           intent(in)    :: env(:,:,:)
        real, optional, contiguous, intent(in)    :: precond(:,:,:), mask(:,:,:)
        if( allocated(self%env) ) deallocate(self%env)
        allocate(self%env, source=env)
        if( present(precond) )then
            if( allocated(self%precond) ) deallocate(self%precond)
            allocate(self%precond, source=precond)
        endif
        if( present(mask) )then
            if( allocated(self%mask) ) deallocate(self%mask)
            allocate(self%mask, source=mask)
        endif
    end subroutine capture_set_weights

    subroutine capture_finish( self, x )
        class(rec_capture_device), intent(inout) :: self
        real, contiguous,          intent(out)   :: x(:,:,:)
        x = 0.
    end subroutine capture_finish

    ! idempotent
    subroutine capture_kill( self )
        class(rec_capture_device), intent(inout) :: self
        if( allocated(self%b)        ) deallocate(self%b)
        if( allocated(self%khat)     ) deallocate(self%khat)
        if( allocated(self%ml_prior) ) deallocate(self%ml_prior)
        if( allocated(self%env)      ) deallocate(self%env)
        if( allocated(self%precond)  ) deallocate(self%precond)
        if( allocated(self%mask)     ) deallocate(self%mask)
        self%lambda   = 0.
        self%l_loaded = .false.
    end subroutine capture_kill

    ! a nonzero right-hand side, a zero start and unit scalars, so the solve takes one step and stops
    subroutine capture_norms( self, bb, xx )
        class(rec_capture_device), intent(inout) :: self
        real(real64),              intent(out)   :: bb, xx
        bb = 1._real64
        xx = 0._real64
        if( .not. self%l_loaded ) THROW_HARD('norms before a load; rec_capture_device')
    end subroutine capture_norms

    subroutine capture_residual( self, warm, rr, hh, bh )
        class(rec_capture_device), intent(inout) :: self
        logical,                   intent(in)    :: warm
        real(real64),              intent(out)   :: rr, hh, bh
        rr = 0._real64
        hh = 0._real64
        bh = 0._real64
        if( warm .and. .not. self%l_loaded ) THROW_HARD('residual before a load; rec_capture_device')
    end subroutine capture_residual

    subroutine capture_rescale( self, scale, rr, xx )
        class(rec_capture_device), intent(inout) :: self
        real,                      intent(in)    :: scale
        real(real64),              intent(out)   :: rr, xx
        rr = 0._real64
        xx = 0._real64
        if( scale /= scale ) THROW_HARD('rescale by NaN; rec_capture_device')
    end subroutine capture_rescale

    subroutine capture_zero( self )
        class(rec_capture_device), intent(inout) :: self
        if( .not. self%l_loaded ) THROW_HARD('a vector operation before a load; rec_capture_device')
    end subroutine capture_zero

    function capture_scalar( self ) result( value )
        class(rec_capture_device), intent(inout) :: self
        real(real64) :: value
        value = 1._real64
        if( .not. self%l_loaded ) THROW_HARD('a vector operation before a load; rec_capture_device')
    end function capture_scalar

    subroutine capture_direction( self, beta )
        class(rec_capture_device), intent(inout) :: self
        real,                      intent(in)    :: beta
        if( beta /= beta ) THROW_HARD('direction by NaN; rec_capture_device')
    end subroutine capture_direction

    subroutine capture_advance( self, alpha, replace, need_z, norms )
        class(rec_capture_device), intent(inout) :: self
        real,                      intent(in)    :: alpha
        logical,                   intent(in)    :: replace, need_z
        type(pcg_step_norms),      intent(out)   :: norms
        norms = pcg_step_norms(0._real64, 0._real64, 0._real64, 0._real64)
        if( alpha /= alpha .and. (replace .or. need_z) ) THROW_HARD('advance by NaN; rec_capture_device')
    end subroutine capture_advance

end module simple_test_rec_capture_fixture
